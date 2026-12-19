import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/native_bridge.dart';

void main() {
  test('pairs WASAPI endpoints by card and ignores unrelated outputs', () {
    const outputs = ['Speakers (Other USB)', '扬声器 (Realtek(R) Audio)'];
    expect(
      matchingAudioOutput('[WASAPI] 麦克风 (Realtek(R) Audio)', outputs),
      outputs.last,
    );
    expect(matchingAudioOutput('[WASAPI] Mic (USB)', outputs), isNull);
    expect(matchingAudioOutput('[CoreAudio] Studio', ['Studio']), 'Studio');
    expect(
      matchingAudioOutput('[WASAPI] 输入（声卡 A）', ['输出 (声卡 A)']),
      '输出 (声卡 A)',
    );
  });

  test('missing library reports an error instead of silent capture', () async {
    final bridge = NativeBridge(
      libraryPath: 'missing-audio-engine-for-test.dll',
    );
    expect(bridge.listInputDevices, throwsA(isA<AudioBackendException>()));
    await expectLater(
      bridge.startCapture('input'),
      throwsA(isA<AudioBackendException>()),
    );
    expect(bridge.audioChunk.value, isNull);
    expect(bridge.inputLevel.value, 0);
    await bridge.stopCapture();
  });
}
