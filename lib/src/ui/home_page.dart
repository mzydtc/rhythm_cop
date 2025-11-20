import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/input_source.dart';
import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/subdivision.dart';
import '../services/audio_controller.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final AudioController _controller = AudioController();

  @override
  void initState() {
    super.initState();
    _controller.refreshDevices();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Rhythm Cop · 桌面/文件双模式'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopBar(context),
            const SizedBox(height: 12),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 360, child: _buildControls(context)),
                  const SizedBox(width: 12),
                  Expanded(child: _buildRightPane(context)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Row(
      children: [
        ValueListenableBuilder<InputSource>(
          valueListenable: _controller.inputSource,
          builder: (context, source, _) {
            return SegmentedButton<InputSource>(
              segments: const [
                ButtonSegment(
                  value: InputSource.liveCapture,
                  label: Text('实时录音'),
                ),
                ButtonSegment(
                  value: InputSource.fileImport,
                  label: Text('导入音频'),
                ),
              ],
              selected: {source},
              onSelectionChanged: (selection) {
                _controller.inputSource.value = selection.first;
              },
            );
          },
        ),
        const SizedBox(width: 12),
        ValueListenableBuilder<bool>(
          valueListenable: _controller.isCapturing,
          builder: (context, running, _) {
            return ElevatedButton.icon(
              icon: Icon(running ? Icons.stop : Icons.play_arrow),
              label: Text(running ? '停止' : '开始'),
              onPressed: () {
                if (running) {
                  _controller.stop();
                } else {
                  _controller.start();
                  _controller.metronomeOn.value = true;
                }
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildControls(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: ListView(
          children: [
            const Text(
              '输入源与设备',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<InputSource>(
              valueListenable: _controller.inputSource,
              builder: (context, source, _) {
                if (source == InputSource.liveCapture) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueListenableBuilder<List<String>>(
                        valueListenable: _controller.devices,
                        builder: (context, devices, _) {
                          return DropdownButton<String>(
                            value: _controller.selectedDevice.value ??
                                (devices.isNotEmpty ? devices.first : null),
                            hint: const Text('选择声卡 / ASIO'),
                            items: devices
                                .map(
                                  (d) => DropdownMenuItem<String>(
                                    value: d,
                                    child: Text(d),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              _controller.selectedDevice.value = value;
                            },
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _controller.refreshDevices,
                        icon: const Icon(Icons.refresh),
                        label: const Text('刷新设备列表'),
                      ),
                    ],
                  );
                } else {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueListenableBuilder<String?>(
                        valueListenable: _controller.selectedFilePath,
                        builder: (context, path, _) {
                          return Text(path ?? '未选择文件');
                        },
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _controller.pickAudioFile,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('选择音频文件'),
                      ),
                    ],
                  );
                }
              },
            ),
            const SizedBox(height: 16),
            const Text(
              '节拍与公差',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<MetronomeSettings>(
              valueListenable: _controller.metronome,
              builder: (context, settings, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('BPM'),
                        Expanded(
                          child: Slider(
                            min: 40,
                            max: 220,
                            value: settings.bpm,
                            label: settings.bpm.toStringAsFixed(0),
                            onChanged: (value) {
                              _controller.updateMetronome(bpm: value);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 60,
                          child: Text(
                            settings.bpm.toStringAsFixed(0),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('拍号'),
                        const SizedBox(width: 12),
                        DropdownButton<int>(
                          value: settings.beatsPerBar,
                          items: const [2, 3, 4, 5, 6, 7]
                              .map((v) => DropdownMenuItem<int>(
                                    value: v,
                                    child: Text(v.toString()),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              _controller.updateMetronome(beatsPerBar: v);
                            }
                          },
                        ),
                        const Text('/'),
                        DropdownButton<int>(
                          value: settings.beatUnit,
                          items: const [2, 4, 8]
                              .map((v) => DropdownMenuItem<int>(
                                    value: v,
                                    child: Text(v.toString()),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              _controller.updateMetronome(beatUnit: v);
                            }
                          },
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('分割'),
                        const SizedBox(width: 12),
                        DropdownButton<Subdivision>(
                          value: settings.subdivision,
                          items: Subdivision.values
                              .map(
                                (s) => DropdownMenuItem<Subdivision>(
                                  value: s,
                                  child: Text(s.label),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              _controller.updateMetronome(subdivision: value);
                            }
                          },
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('允差 (ms)'),
                        Expanded(
                          child: Slider(
                            min: 2,
                            max: 40,
                            value: settings.toleranceMs,
                            label: settings.toleranceMs.toStringAsFixed(0),
                            onChanged: (value) {
                              _controller.updateMetronome(toleranceMs: value);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 60,
                          child: Text(
                            settings.toleranceMs.toStringAsFixed(0),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('校准 (ms)'),
                        Expanded(
                          child: Slider(
                            min: -100,
                            max: 100,
                            value: settings.calibrationMs,
                            label: settings.calibrationMs.toStringAsFixed(0),
                            onChanged: (value) {
                              _controller.updateMetronome(calibrationMs: value);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 60,
                          child: Text(
                            settings.calibrationMs.toStringAsFixed(0),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            OnsetList(onsets: _controller.recentOnsets),
          ],
        ),
      ),
    );
  }

  Widget _buildRightPane(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const LegendBar(),
              const SizedBox(height: 8),
              Expanded(
                child: WaveformView(
                  onsets: _controller.recentOnsets,
                  settings: _controller.metronome,
                  metronomeOn: _controller.metronomeOn,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TimingSummary(onsets: _controller.recentOnsets),
      ],
    );
  }
}
