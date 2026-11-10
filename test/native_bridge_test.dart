import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/native_bridge.dart';

void main() {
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
