use super::{clear_error, lock, set_error, AcAudioBuffer};
use once_cell::sync::Lazy;
use std::io::{Seek, SeekFrom, Write};
use std::{fs::File, sync::Mutex};
use symphonia::core::{
    audio::SampleBuffer,
    codecs::{Decoder, DecoderOptions},
    errors::Error,
    formats::{FormatOptions, FormatReader},
    io::MediaSourceStream,
    meta::MetadataOptions,
    probe::Hint,
};

struct FileAudio {
    format: Box<dyn FormatReader>,
    decoder: Box<dyn Decoder>,
    track: u32,
    pending: Vec<f32>,
    offset: usize,
    channels: u32,
    rate: u32,
    frames: u64,
    duration_ms: Option<f64>,
}
static FILE_AUDIO: Lazy<Mutex<Option<FileAudio>>> = Lazy::new(|| Mutex::new(None));

impl FileAudio {
    fn open(path: &str) -> Result<Self, String> {
        let file = File::open(path).map_err(|e| format!("无法读取录音文件：{e}"))?;
        let source = MediaSourceStream::new(Box::new(file), Default::default());
        let mut hint = Hint::new();
        if let Some(ext) = std::path::Path::new(path)
            .extension()
            .and_then(|e| e.to_str())
        {
            hint.with_extension(ext);
        }
        let probed = symphonia::default::get_probe()
            .format(
                &hint,
                source,
                &FormatOptions::default(),
                &MetadataOptions::default(),
            )
            .map_err(|e| format!("无法识别音频格式：{e}"))?;
        let format = probed.format;
        let track = format
            .tracks()
            .iter()
            .find(|t| t.codec_params.codec != symphonia::core::codecs::CODEC_TYPE_NULL)
            .ok_or("文件中没有音频轨道")?;
        let decoder = symphonia::default::get_codecs()
            .make(&track.codec_params, &DecoderOptions::default())
            .map_err(|e| format!("无法解码录音：{e}"))?;
        let total_frames = track.codec_params.n_frames;
        let time_base = track.codec_params.time_base;
        let track = track.id;
        let mut reader = Self {
            format,
            decoder,
            track,
            pending: Vec::new(),
            offset: 0,
            channels: 0,
            rate: 0,
            frames: 0,
            duration_ms: None,
        };
        if !reader.next_block()? {
            return Err("录音文件没有音频采样".into());
        }
        reader.duration_ms = total_frames.map(|frames| {
            if let Some(base) = time_base {
                let time = base.calc_time(frames);
                (time.seconds as f64 + time.frac) * 1000.0
            } else {
                frames as f64 * 1000.0 / f64::from(reader.rate)
            }
        });
        Ok(reader)
    }
    fn next_block(&mut self) -> Result<bool, String> {
        loop {
            let packet = match self.format.next_packet() {
                Ok(packet) => packet,
                Err(Error::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => {
                    return Ok(false)
                }
                Err(e) => return Err(format!("读取录音失败：{e}")),
            };
            if packet.track_id() != self.track {
                continue;
            }
            let decoded = self
                .decoder
                .decode(&packet)
                .map_err(|e| format!("录音数据损坏或无法解码：{e}"))?;
            let spec = *decoded.spec();
            let channels = spec.channels.count() as u32;
            if channels == 0 || channels > 2 || spec.rate == 0 {
                return Err("仅支持单声道或立体声录音".into());
            }
            if self.rate != 0 && (self.rate != spec.rate || self.channels != channels) {
                return Err("录音中途改变采样格式，无法保持统一时间轴".into());
            }
            let mut buffer = SampleBuffer::<f32>::new(decoded.capacity() as u64, spec);
            buffer.copy_interleaved_ref(decoded);
            self.pending = buffer.samples().to_vec();
            self.offset = 0;
            self.rate = spec.rate;
            self.channels = channels;
            if !self.pending.is_empty() {
                return Ok(true);
            }
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn ac_open_file(path: *const u8, length: usize) -> bool {
    *lock(&FILE_AUDIO) = None;
    crate::analysis::ac_analysis_reset(false);
    if path.is_null() || length == 0 {
        set_error("未指定录音文件");
        return false;
    }
    let result = std::str::from_utf8(std::slice::from_raw_parts(path, length))
        .map_err(|e| e.to_string())
        .and_then(FileAudio::open);
    match result {
        Ok(reader) => {
            *lock(&FILE_AUDIO) = Some(reader);
            crate::analysis::ac_analysis_reset(true);
            clear_error();
            true
        }
        Err(e) => {
            set_error(e);
            false
        }
    }
}

/// Duration from the selected track metadata. Zero means unknown.
#[no_mangle]
pub extern "C" fn ac_file_duration_ms() -> f64 {
    lock(&FILE_AUDIO)
        .as_ref()
        .and_then(|reader| reader.duration_ms)
        .unwrap_or(0.0)
}

/// Returns frames, zero at EOF, or -1 on a decoding error.
#[no_mangle]
pub unsafe extern "C" fn ac_read_file(
    out: *mut f32,
    max_frames: u32,
    metadata: *mut AcAudioBuffer,
) -> i32 {
    if out.is_null() || metadata.is_null() || max_frames == 0 {
        set_error("音频读取参数无效");
        return -1;
    }
    let mut guard = lock(&FILE_AUDIO);
    let Some(reader) = guard.as_mut() else {
        set_error("未打开录音文件");
        return -1;
    };
    if reader.offset == reader.pending.len() {
        match reader.next_block() {
            Ok(true) => (),
            Ok(false) => {
                crate::analysis::finish_file();
                clear_error();
                return 0;
            }
            Err(e) => {
                set_error(e);
                return -1;
            }
        }
    }
    let samples =
        (max_frames as usize * reader.channels as usize).min(reader.pending.len() - reader.offset);
    std::ptr::copy_nonoverlapping(reader.pending.as_ptr().add(reader.offset), out, samples);
    crate::analysis::process_file(
        &reader.pending[reader.offset..reader.offset + samples],
        reader.rate,
        reader.channels,
        reader.frames,
    );
    reader.offset += samples;
    let frames = samples as u32 / reader.channels;
    reader.frames += u64::from(frames);
    metadata.write(AcAudioBuffer {
        frames: out,
        frame_count: frames,
        channels: reader.channels,
        sample_rate: reader.rate,
        timestamp_ms: (reader.frames - 1) as f64 * 1000.0 / f64::from(reader.rate),
    });
    clear_error();
    frames as i32
}

#[no_mangle]
pub extern "C" fn ac_close_file() {
    *lock(&FILE_AUDIO) = None;
    crate::analysis::ac_analysis_reset(false);
    clear_error();
}

pub(crate) fn decode_all(path: &str) -> Result<(Vec<f32>, u32, u32), String> {
    let mut reader = FileAudio::open(path)?;
    let rate = reader.rate;
    let channels = reader.channels;
    let mut samples = Vec::new();
    loop {
        samples.extend_from_slice(&reader.pending);
        if !reader.next_block()? {
            break;
        }
    }
    Ok((samples, rate, channels))
}

#[cfg(windows)]
pub(crate) fn render_vst3(
    config: &crate::EffectConfig,
    source: &str,
    destination: &str,
) -> Result<(), String> {
    use std::io::BufWriter;

    const BLOCK_FRAMES: usize = 512;
    let mut reader = FileAudio::open(source)?;
    let mut effect = config.open(reader.rate, BLOCK_FRAMES, true)?;
    let input_channels = reader.channels as usize;
    let output_channels = effect.output_channels();
    let latency = effect.latency();
    if latency > reader.rate as usize * 60 {
        return Err("插件报告的延迟超过 60 秒，无法渲染。".into());
    }
    let mut file = BufWriter::new(File::create(destination).map_err(|e| e.to_string())?);
    file.write_all(&[0; 44]).map_err(|e| e.to_string())?;
    let mut bytes = 0;
    let mut skip = latency;
    let mut render = |input: &[f32]| -> Result<(), String> {
        let [left, right] = effect
            .process(input, input_channels)
            .map_err(|()| "VST3 渲染失败。")?;
        let start = skip.min(left.len());
        skip -= start;
        bytes += ((left.len() - start) * output_channels * 4) as u64;
        if bytes > u32::MAX as u64 - 36 {
            return Err("WAV 超过 4 GB".into());
        }
        for (left, right) in left[start..].iter().zip(&right[start..]) {
            file.write_all(&left.to_le_bytes())
                .map_err(|e| e.to_string())?;
            if output_channels == 2 {
                file.write_all(&right.to_le_bytes())
                    .map_err(|e| e.to_string())?;
            }
        }
        Ok(())
    };
    loop {
        for block in reader.pending.chunks(BLOCK_FRAMES * input_channels) {
            render(block)?;
        }
        if !reader.next_block()? {
            break;
        }
    }
    // Flush the reported latency so the rendered file keeps the dry timeline.
    let silence = vec![0.0; BLOCK_FRAMES * input_channels];
    let mut remaining = latency;
    while remaining != 0 {
        let frames = remaining.min(BLOCK_FRAMES);
        render(&silence[..frames * input_channels])?;
        remaining -= frames;
    }
    write_wav_header(&mut file, bytes, reader.rate, output_channels as u32)?;
    file.flush().map_err(|e| e.to_string())?;
    file.get_ref().sync_all().map_err(|e| e.to_string())
}

fn write_wav_header(
    file: &mut (impl Seek + Write),
    bytes: u64,
    rate: u32,
    channels: u32,
) -> Result<(), String> {
    let mut header = Vec::with_capacity(44);
    header.extend_from_slice(b"RIFF");
    header.extend_from_slice(&((bytes + 36) as u32).to_le_bytes());
    header.extend_from_slice(b"WAVEfmt ");
    header.extend_from_slice(&16u32.to_le_bytes());
    header.extend_from_slice(&3u16.to_le_bytes());
    header.extend_from_slice(&(channels as u16).to_le_bytes());
    header.extend_from_slice(&rate.to_le_bytes());
    header.extend_from_slice(&(rate * channels * 4).to_le_bytes());
    header.extend_from_slice(&((channels * 4) as u16).to_le_bytes());
    header.extend_from_slice(&32u16.to_le_bytes());
    header.extend_from_slice(b"data");
    header.extend_from_slice(&(bytes as u32).to_le_bytes());
    file.seek(SeekFrom::Start(0)).map_err(|e| e.to_string())?;
    file.write_all(&header).map_err(|e| e.to_string())
}

#[no_mangle]
pub unsafe extern "C" fn ac_export_wav(
    source: *const u8,
    source_len: usize,
    destination: *const u8,
    destination_len: usize,
) -> bool {
    let result: Result<(), String> = (|| {
        if source.is_null() || destination.is_null() {
            return Err("路径为空".into());
        }
        let source = std::str::from_utf8(std::slice::from_raw_parts(source, source_len))
            .map_err(|e| e.to_string())?;
        let destination =
            std::str::from_utf8(std::slice::from_raw_parts(destination, destination_len))
                .map_err(|e| e.to_string())?;
        let mut reader = FileAudio::open(source)?;
        let mut file = File::create(destination).map_err(|e| e.to_string())?;
        file.write_all(&[0u8; 44]).map_err(|e| e.to_string())?;
        let mut bytes: u64 = 0;
        loop {
            for sample in &reader.pending {
                file.write_all(&sample.to_le_bytes())
                    .map_err(|e| e.to_string())?;
                bytes += 4;
            }
            if bytes > u32::MAX as u64 - 36 {
                return Err("WAV 超过 4 GB".into());
            }
            if !reader.next_block()? {
                break;
            }
        }
        write_wav_header(&mut file, bytes, reader.rate, reader.channels)?;
        file.sync_all().map_err(|e| e.to_string())?;
        Ok(())
    })();
    match result {
        Ok(()) => {
            clear_error();
            true
        }
        Err(e) => {
            set_error(e);
            false
        }
    }
}
