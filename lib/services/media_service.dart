// Camera / gallery / document picking. Works on Android, iOS and Web (no dart:io).
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

class PickedMedia {
  const PickedMedia({required this.bytes, required this.name, this.path});
  final Uint8List bytes;
  final String name;

  /// Local file path on mobile (used by ML Kit); null on web.
  final String? path;

  bool get isPdf => name.toLowerCase().endsWith('.pdf');
}

class MediaService {
  final _picker = ImagePicker();

  /// Camera on mobile; on web the browser shows a file chooser (camera on phones).
  /// Images are downscaled to <= 2000px / q85 to keep the on-device vault small.
  Future<PickedMedia?> pickImage({bool camera = true}) async {
    final x = await _picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 85,
    );
    if (x == null) return null;
    return PickedMedia(bytes: await x.readAsBytes(), name: x.name, path: x.path.startsWith('blob:') ? null : x.path);
  }

  /// PDF or image document (agreements, bills, ID scans).
  Future<PickedMedia?> pickDocument({List<String> extensions = const ['pdf', 'jpg', 'jpeg', 'png']}) async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: extensions);
    if (f == null) return null;
    return PickedMedia(bytes: await f.readAsBytes(), name: f.name, path: f.path);
  }
}

/// Test/demo double that returns a generated photo (no plugins).
class FakeMediaService extends MediaService {
  int _n = 0;

  @override
  Future<PickedMedia?> pickImage({bool camera = true}) async => PickedMedia(bytes: demoPhoto(_n++), name: 'demo_$_n.png');

  @override
  Future<PickedMedia?> pickDocument({List<String> extensions = const []}) async =>
      PickedMedia(bytes: demoPhoto(_n++), name: 'demo_doc_$_n.png');
}

/// Small synthetic "photo" (gradient + label band) used by demo data and tests.
Uint8List demoPhoto(int seed, {int width = 320, int height = 240}) {
  final im = img.Image(width: width, height: height);
  final r = (seed * 53) % 200 + 30, g = (seed * 97) % 200 + 30, b = (seed * 31) % 200 + 30;
  for (final p in im) {
    p
      ..r = (r + p.x * 40 ~/ width).clamp(0, 255)
      ..g = (g + p.y * 40 ~/ height).clamp(0, 255)
      ..b = b;
  }
  img.fillRect(im, x1: 0, y1: height - 36, x2: width, y2: height, color: img.ColorRgb8(20, 20, 20));
  img.drawString(im, 'RentShield demo #$seed', font: img.arial14, x: 10, y: height - 26, color: img.ColorRgb8(255, 255, 255));
  return img.encodePng(im);
}
