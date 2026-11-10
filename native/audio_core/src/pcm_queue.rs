use ringbuf::{
    traits::{Consumer, Observer, Producer, Split},
    HeapCons, HeapProd, HeapRb,
};

#[derive(Clone, Copy)]
pub enum Packet {
    Samples {
        first_frame: u64,
        len: usize,
        discontinuity: bool,
    },
    Start {
        frame: u64,
        generation: u64,
    },
    End(u64),
}

pub struct PcmWriter {
    samples: HeapProd<f32>,
    packets: HeapProd<Packet>,
}

pub struct PcmReader {
    samples: HeapCons<f32>,
    packets: HeapCons<Packet>,
    next: Option<Packet>,
    channels: usize,
}

pub fn pcm_queue(frames: usize, channels: usize) -> (PcmWriter, PcmReader) {
    let (samples_out, samples_in) = HeapRb::new(frames * channels).split();
    // Driver packets are normally at least 16 frames. Very small packets may
    // fill the descriptor ring first, which is handled like any other gap.
    let (packets_out, packets_in) = HeapRb::new(frames.div_ceil(16) + 2).split();
    (
        PcmWriter {
            samples: samples_out,
            packets: packets_out,
        },
        PcmReader {
            samples: samples_in,
            packets: packets_in,
            next: None,
            channels,
        },
    )
}

impl PcmWriter {
    pub fn push(&mut self, samples: &[f32], first_frame: u64, discontinuity: bool) -> bool {
        if samples.is_empty() {
            return true;
        }
        // Commit a whole block or none of it. Publish its descriptor after
        // writing PCM and leave a slot available for the end marker.
        if self.packets.vacant_len() < 2 || self.samples.vacant_len() < samples.len() {
            return false;
        }
        let written = self.samples.push_slice(samples);
        debug_assert_eq!(written, samples.len());
        let result = self.packets.try_push(Packet::Samples {
            first_frame,
            len: written,
            discontinuity,
        });
        debug_assert!(result.is_ok());
        true
    }

    pub fn start(&mut self, frame: u64, generation: u64) -> bool {
        self.packets.vacant_len() >= 2
            && self
                .packets
                .try_push(Packet::Start { frame, generation })
                .is_ok()
    }

    pub fn end(&mut self, frame: u64) {
        let result = self.packets.try_push(Packet::End(frame));
        debug_assert!(result.is_ok());
    }
}

impl PcmReader {
    pub fn read(&mut self, out: &mut [f32]) -> Option<Packet> {
        let first = self.next.take().or_else(|| self.packets.try_pop())?;
        let Packet::Samples {
            first_frame,
            discontinuity,
            ..
        } = first
        else {
            return Some(first);
        };
        let mut next = Some(first);
        let mut written = 0;
        let limit = out.len() / self.channels * self.channels;
        while let Some(Packet::Samples {
            first_frame: frame,
            len,
            discontinuity: gap,
        }) = next
        {
            if written == limit
                || (written > 0 && (gap || frame != first_frame + (written / self.channels) as u64))
            {
                break;
            }
            let count = len.min(limit - written);
            let n = self.samples.pop_slice(&mut out[written..written + count]);
            debug_assert_eq!(n, count);
            written += n;
            if n < len {
                next = Some(Packet::Samples {
                    first_frame: frame + (n / self.channels) as u64,
                    len: len - n,
                    discontinuity: false,
                });
                break;
            }
            next = self.packets.try_pop();
        }
        self.next = next;
        Some(Packet::Samples {
            first_frame,
            len: written,
            discontinuity,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_full_pcm_queue_drops_a_whole_block_and_keeps_the_end_marker() {
        let (mut producer, mut consumer) = pcm_queue(64, 2);
        assert!(producer.start(100, 1));
        assert!(producer.push(&[0.1; 96], 100, false));
        assert!(!producer.push(&[0.9; 64], 148, false));
        assert!(matches!(
            consumer.read(&mut [0.0; 128]),
            Some(Packet::Start {
                frame: 100,
                generation: 1
            })
        ));
        let mut output = [0.0; 128];
        assert!(matches!(
            consumer.read(&mut output),
            Some(Packet::Samples {
                first_frame: 100,
                len: 96,
                ..
            })
        ));
        assert_eq!(output[..96], [0.1; 96]);
        assert!(producer.push(&[0.2; 64], 180, false));
        producer.end(212);
        assert!(matches!(
            consumer.read(&mut output),
            Some(Packet::Samples {
                first_frame: 180,
                len: 64,
                ..
            })
        ));
        assert_eq!(output[..64], [0.2; 64]);
        assert!(matches!(consumer.read(&mut output), Some(Packet::End(212))));
    }
}
