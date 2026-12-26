import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openfamily/services/chat_service.dart';

void main() {
  test('a photo is sent as what it is: Android keeps screenshots as PNG', () {
    expect(photoContentType(Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D])), 'image/png');
    expect(photoContentType(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
  });
}
