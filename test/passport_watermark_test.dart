import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/passport/passport_watermark_service.dart';

/// Solid-colour test image, PNG- or JPEG-encoded.
Uint8List solidImage(int width, int height, {int r = 200, int g = 60, int b = 40, bool jpeg = false}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return jpeg ? img.encodeJpg(image, quality: 95) : img.encodePng(image);
}

/// 60x40 RGBA PNG: left half opaque brick red; right half holds a "secret"
/// green hidden by alpha (fully transparent on top, alpha 128 below).
Uint8List hiddenColourPng() {
  final image = img.Image(width: 60, height: 40, numChannels: 4);
  for (final p in image) {
    if (p.x < 30) {
      p
        ..r = 200
        ..g = 60
        ..b = 40
        ..a = 255;
    } else {
      p
        ..r = 10
        ..g = 220
        ..b = 30
        ..a = p.y < 20 ? 0 : 128;
    }
  }
  return img.encodePng(image);
}

bool containsBytes(Uint8List haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// Every stream of [pdf] as (dictionary, raw bytes), sliced by its /Length.
List<(String, Uint8List)> pdfStreams(Uint8List pdf) => [
      for (final m in RegExp(r'<<([^<>]*)>>\s*stream\r?\n').allMatches(latin1.decode(pdf)))
        (
          m.group(1)!,
          pdf.sublist(m.end, m.end + int.parse(RegExp(r'/Length (\d+)').firstMatch(m.group(1)!)!.group(1)!)),
        ),
    ];

/// Embedded image XObjects (raw DCT data, i.e. complete JPEG files).
List<Uint8List> pdfJpegs(Uint8List pdf) => [
      for (final (dict, data) in pdfStreams(pdf))
        if (dict.contains('/DCTDecode')) data,
    ];

/// Inflated page content streams; text shows up as `[(word)]TJ`.
List<String> pdfPageContents(Uint8List pdf) => [
      for (final (dict, data) in pdfStreams(pdf))
        if (dict.contains('/FlateDecode') && !dict.contains('/Subtype'))
          latin1.decode(const ZLibDecoder().decodeBytes(data)),
    ];

/// Independent Verhoeff generator (Wikipedia tables), so the library is not
/// checked against itself.
int referenceCheckDigit(String digits) {
  const d = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
    [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
    [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
    [4, 0, 1, 2, 3, 9, 5, 6, 7, 8],
    [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
    [6, 5, 9, 8, 7, 1, 0, 4, 3, 2],
    [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
    [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
    [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
  ];
  const p = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
    [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
    [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
    [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
    [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
    [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
    [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
  ];
  const inv = [0, 4, 3, 2, 1, 5, 6, 7, 8, 9];
  final reversed = digits.split('').reversed.map(int.parse).toList();
  var c = 0;
  for (var i = 0; i < reversed.length; i++) {
    c = d[c][p[(i + 1) % 8][reversed[i]]];
  }
  return inv[c];
}

final purpose = PassportPurpose(
  flatLabel: 'A-1203, Tower A',
  recipient: 'Owner Mr. Rao / Broker',
  validUntil: DateTime(2026, 12, 31),
);

const profile = RenterProfile(
  fullName: 'Priya Sharma',
  phone: '+91 98765 43210',
  email: 'priya@example.com',
  employer: 'Acme Software Pvt Ltd',
  designation: 'Senior Engineer',
  currentAddress: '12, MG Road, Bengaluru 560001',
  permanentAddress: '4, Civil Lines, Jaipur 302006',
  monthlyIncomeBand: 'Rs. 1-1.5 lakh',
  emergencyContactName: 'Rohit Sharma',
  emergencyContactPhone: '+91 91234 56789',
);

void main() {
  group('watermarkText', () {
    test('is exactly the purpose sentence with em dashes', () {
      expect(
        watermarkText(purpose),
        'FOR FLAT VERIFICATION ONLY — A-1203, Tower A — VALID UNTIL 31 Dec 2026 — DO NOT REUSE',
      );
    });

    test('pdfSafe turns it into plain " - " separators', () {
      expect(
        pdfSafe(watermarkText(purpose)),
        'FOR FLAT VERIFICATION ONLY - A-1203, Tower A - VALID UNTIL 31 Dec 2026 - DO NOT REUSE',
      );
    });
  });

  group('Verhoeff / isValidAadhaar', () {
    test('hand-verified known-valid number', () {
      // 2341 2341 2346, digits right-to-left with c = d[c][p[i % 8][digit]]:
      // i0 6:p=6 c0->6 | i1 4:p=2 c6->9 | i2 3:p=3 c9->6 | i3 2:p=1 c6->5
      // i4 1:p=4 c5->6 | i5 4:p=5 c6->1 | i6 3:p=3 c1->4 | i7 2:p=4 c4->3
      // i8 1:p=1 c3->4 | i9 4:p=2 c4->1 | i10 3:p=3 c1->4 | i11 2:p=1 c4->0 => valid
      expect(isValidAadhaar('2341 2341 2346'), isTrue);
      expect(isValidAadhaar('234123412346'), isTrue);
      expect(isValidAadhaar('2341-2341-2346'), isTrue);
      // UIDAI sandbox test number.
      expect(isValidAadhaar('9999 4105 7058'), isTrue);
    });

    test('verhoeffCheckDigit matches published vectors', () {
      // Wikipedia / Rosetta Code: 236 -> 3, 12345 -> 1, 123456789012 -> 0.
      expect(verhoeffCheckDigit('236'), 3);
      expect(verhoeffCheckDigit('12345'), 1);
      expect(verhoeffCheckDigit('123456789012'), 0);
      expect(verhoeffCheckDigit('23412341234'), 6);
    });

    test('numbers built with an independent generator validate', () {
      final rnd = math.Random(42);
      for (var n = 0; n < 200; n++) {
        final prefix = '${2 + rnd.nextInt(8)}${List.generate(10, (_) => rnd.nextInt(10)).join()}';
        final check = referenceCheckDigit(prefix);
        expect(verhoeffCheckDigit(prefix), check, reason: prefix);
        expect(isValidAadhaar('$prefix$check'), isTrue, reason: '$prefix$check');
      }
    });

    test('every single-digit substitution is rejected', () {
      const valid = '234123412346';
      for (var i = 0; i < valid.length; i++) {
        for (var digit = 0; digit <= 9; digit++) {
          if (valid[i] == '$digit') continue;
          final mutated = valid.replaceRange(i, i + 1, '$digit');
          expect(isValidAadhaar(mutated), isFalse, reason: mutated);
        }
      }
    });

    test('adjacent transpositions are rejected', () {
      const valid = '999941057058';
      for (var i = 0; i < valid.length - 1; i++) {
        if (valid[i] == valid[i + 1]) continue;
        final swapped = valid.substring(0, i) + valid[i + 1] + valid[i] + valid.substring(i + 2);
        expect(isValidAadhaar(swapped), isFalse, reason: swapped);
      }
    });

    test('checksum-valid numbers starting with 0 or 1 are rejected', () {
      for (final prefix in ['0234123412', '1234123412'].map((s) => '${s}3')) {
        final number = '$prefix${referenceCheckDigit(prefix)}';
        expect(number.length, 12);
        expect(isValidAadhaar(number), isFalse, reason: number);
      }
    });

    test('wrong length or non-digits are rejected', () {
      for (final bad in ['', '23412341234', '2341234123460', '2341 2341 234A', '2341.2341.2346', '२३४१२३४१२३४६']) {
        expect(isValidAadhaar(bad), isFalse, reason: bad);
      }
    });

    test('verhoeffCheckDigit rejects non-digit input', () {
      expect(() => verhoeffCheckDigit(''), throwsArgumentError);
      expect(() => verhoeffCheckDigit('12a'), throwsArgumentError);
      expect(() => verhoeffCheckDigit('12 3'), throwsArgumentError);
    });
  });

  group('maskAadhaarNumber', () {
    test('keeps only the last 4 digits in UIDAI format', () {
      expect(maskAadhaarNumber('2341 2341 2346'), 'XXXX XXXX 2346');
      expect(maskAadhaarNumber('234123412346'), 'XXXX XXXX 2346');
      expect(maskAadhaarNumber('2341-2341-2346'), 'XXXX XXXX 2346');
      expect(maskAadhaarNumber(' 2341  2341\t2346 '), 'XXXX XXXX 2346');
    });

    test('does not require a valid checksum', () {
      expect(maskAadhaarNumber('1111 1111 1111'), 'XXXX XXXX 1111');
    });

    test('throws ArgumentError unless exactly 12 digits', () {
      for (final bad in ['', '2341 2341 234', '2341 2341 23466', '2341 2341 234X', '2341/2341/2346']) {
        expect(() => maskAadhaarNumber(bad), throwsArgumentError, reason: bad);
      }
    });
  });

  group('PAN', () {
    test('isValidPan accepts AAAAA9999A, case-insensitive and trimmed', () {
      expect(isValidPan('ABCDE1234F'), isTrue);
      expect(isValidPan('abcde1234f'), isTrue);
      expect(isValidPan(' ABCDE1234F '), isTrue);
    });

    test('isValidPan rejects malformed values', () {
      for (final bad in ['', 'ABCD1234F', 'ABCDEF1234', 'ABCDE12345', 'ABCDE1234', '1BCDE1234F', 'ABCDE123FF', 'ABCDE1234FG', 'ABC DE1234F']) {
        expect(isValidPan(bad), isFalse, reason: bad);
      }
    });

    test('maskPan hides letters and keeps the 4 digits', () {
      expect(maskPan('ABCDE1234F'), 'XXXXX1234X');
      expect(maskPan(' pqrst9876z '), 'XXXXX9876X');
      expect(() => maskPan('ABCDE12345'), throwsArgumentError);
    });
  });

  group('MaskRegion', () {
    test('keeps in-range values', () {
      final r = MaskRegion(left: 0.1, top: 0.2, width: 0.3, height: 0.4);
      expect([r.left, r.top, r.width, r.height], [0.1, 0.2, 0.3, 0.4]);
    });

    test('clamps origin to 0..1 and size to the remaining image', () {
      final r = MaskRegion(left: -0.5, top: 1.5, width: 2, height: 0.5);
      expect([r.left, r.top, r.width, r.height], [0.0, 1.0, 1.0, 0.0]);

      final overflow = MaskRegion(left: 0.75, top: 0.5, width: 0.5, height: 0.75);
      expect(overflow.width, 0.25);
      expect(overflow.height, 0.5);

      final negative = MaskRegion(left: 0.5, top: 0.5, width: -0.2, height: -1);
      expect([negative.width, negative.height], [0.0, 0.0]);
    });

    test('rejects non-finite values', () {
      expect(() => MaskRegion(left: double.nan, top: 0, width: 0.1, height: 0.1), throwsArgumentError);
      expect(() => MaskRegion(left: 0, top: 0, width: double.infinity, height: 0.1), throwsArgumentError);
    });

    test('JSON round-trips and fromJson clamps', () {
      final r = MaskRegion(left: 0.125, top: 0.25, width: 0.5, height: 0.375);
      expect(MaskRegion.fromJson(r.toJson()), r);
      expect(MaskRegion.fromJson({'left': 0.9, 'top': -1, 'width': 1, 'height': 2}),
          MaskRegion(left: 0.9, top: 0, width: 0.1, height: 1));
      expect(MaskRegion.fromJson({'left': 0, 'top': 0, 'width': 1, 'height': 1}).width, 1.0);
    });

    test('Aadhaar defaults: first-8 box is the left two-thirds of the number box', () {
      const box = MaskRegion.aadhaarNumberDefault;
      const first8 = MaskRegion.aadhaarFirst8Default;
      expect(box, MaskRegion(left: 0.2, top: 0.68, width: 0.6, height: 0.18));
      expect(box.top, greaterThan(0.5), reason: 'number sits in the bottom half');
      expect(box.left + box.width / 2, closeTo(0.5, 1e-9), reason: 'horizontally centred');
      expect(box.top + box.height, lessThanOrEqualTo(1));
      expect(first8.left, box.left);
      expect(first8.top, box.top);
      expect(first8.height, box.height);
      expect(first8.width, closeTo(box.width * 2 / 3, 1e-9));
    });
  });

  group('IdDocumentInput', () {
    final bytes = solidImage(4, 4);

    test('adds the Aadhaar first-8 mask only for Aadhaar with maskAadhaar', () {
      final custom = MaskRegion(left: 0, top: 0, width: 0.2, height: 0.2);
      final aadhaar = IdDocumentInput(type: IdDocumentType.aadhaar, label: 'A', bytes: bytes, maskRegions: [custom]);
      expect(aadhaar.masksAadhaarNumber, isTrue);
      expect(aadhaar.effectiveMaskRegions, [custom, MaskRegion.aadhaarFirst8Default]);

      final unmasked = IdDocumentInput(type: IdDocumentType.aadhaar, label: 'A', bytes: bytes, maskAadhaar: false);
      expect(unmasked.effectiveMaskRegions, isEmpty);

      final pan = IdDocumentInput(type: IdDocumentType.pan, label: 'P', bytes: bytes);
      expect(pan.masksAadhaarNumber, isFalse);
      expect(pan.effectiveMaskRegions, isEmpty);
    });

    test('document types have labels and serialize by name', () {
      for (final t in IdDocumentType.values) {
        expect(t.label, isNotEmpty);
        expect(IdDocumentType.values.byName(t.name), t);
      }
      expect(IdDocumentType.drivingLicence.label, 'Driving licence');
    });
  });

  group('models JSON', () {
    test('RenterProfile round-trips with and without optional fields', () {
      expect(RenterProfile.fromJson(profile.toJson()).toJson(), profile.toJson());

      const minimal = RenterProfile(
        fullName: 'A',
        phone: '1',
        email: 'a@b.c',
        employer: 'E',
        designation: 'D',
        currentAddress: 'Addr',
      );
      final back = RenterProfile.fromJson(minimal.toJson());
      expect(back.permanentAddress, isNull);
      expect(back.emergencyContactPhone, isNull);
      expect(back.toJson(), minimal.toJson());
    });

    test('PassportPurpose round-trips', () {
      final back = PassportPurpose.fromJson(purpose.toJson());
      expect(back.flatLabel, purpose.flatLabel);
      expect(back.recipient, purpose.recipient);
      expect(back.validUntil, purpose.validUntil);
    });
  });

  group('redact', () {
    test('blackens every pixel inside the region and nothing outside', () {
      final out = img.decodePng(redact(solidImage(100, 80),
          [MaskRegion(left: 0.25, top: 0.25, width: 0.5, height: 0.5)]))!;
      expect([out.width, out.height], [100, 80]);
      // 25..74 x 20..59 inclusive.
      for (final p in out) {
        final inside = p.x >= 25 && p.x < 75 && p.y >= 20 && p.y < 60;
        final expected = inside ? [0, 0, 0] : [200, 60, 40];
        expect([p.r, p.g, p.b], expected, reason: '(${p.x}, ${p.y})');
      }
    });

    test('rounds fractional edges outward and handles several regions', () {
      final out = img.decodePng(redact(solidImage(10, 10), [
        MaskRegion(left: 0.05, top: 0, width: 0.1, height: 0.1), // x 0.5..1.5 -> px 0..1
        MaskRegion(left: 0.8, top: 0.8, width: 0.5, height: 0.5), // clamped to the corner
      ]))!;
      expect(out.getPixel(0, 0).r, 0);
      expect(out.getPixel(1, 0).r, 0);
      expect(out.getPixel(2, 0).r, 200);
      expect(out.getPixel(0, 1).r, 200);
      expect(out.getPixel(9, 9).r, 0);
      expect(out.getPixel(8, 8).r, 0);
      expect(out.getPixel(7, 9).r, 200);
    });

    test('never leaves an unmasked sliver: exactly the pixels a region touches go black', () {
      final rnd = math.Random(7);
      final wrong = <String>[];
      for (var n = 0; n < 60; n++) {
        final w = 7 + rnd.nextInt(60);
        final h = 7 + rnd.nextInt(60);
        final r = MaskRegion(
            left: rnd.nextDouble(), top: rnd.nextDouble(), width: rnd.nextDouble() / 2, height: rnd.nextDouble() / 2);
        final out = img.decodePng(redact(solidImage(w, h), [r]))!;
        final x0 = r.left * w, x1 = (r.left + r.width) * w;
        final y0 = r.top * h, y1 = (r.top + r.height) * h;
        for (final p in out) {
          final touches = p.x + 1 > x0 && p.x < x1 && p.y + 1 > y0 && p.y < y1;
          if (p.r != (touches ? 0 : 200)) wrong.add('$r on ${w}x$h at (${p.x}, ${p.y})');
        }
      }
      expect(wrong, isEmpty);
    });

    test('flattens transparency onto white so colour hidden under alpha cannot leak', () {
      final out = img.decodePng(redact(hiddenColourPng(), const []))!;
      expect(out.hasAlpha, isFalse);
      for (final p in out) {
        // alpha 128 over white: round(c * 128 / 255 + 127) for c = 10, 220, 30.
        final expected = p.x < 30
            ? [200, 60, 40]
            : p.y < 20
                ? [255, 255, 255]
                : [132, 237, 142];
        expect([p.r, p.g, p.b], expected, reason: '(${p.x}, ${p.y})');
      }
    });

    test('empty and zero-size regions leave the image untouched', () {
      for (final regions in [
        <MaskRegion>[],
        [MaskRegion(left: 0.33, top: 0.33, width: 0, height: 0.5)],
      ]) {
        final out = img.decodePng(redact(solidImage(30, 30), regions))!;
        expect(out.every((p) => p.r == 200 && p.g == 60 && p.b == 40), isTrue);
      }
    });

    test('label draws white text inside large boxes only, outside untouched', () {
      final region = MaskRegion(left: 0.1, top: 0.1, width: 0.8, height: 0.8);
      final out = img.decodePng(redact(solidImage(200, 100), [region], label: 'MASKED'))!;
      var white = 0;
      for (final p in out) {
        final inside = p.x >= 20 && p.x < 180 && p.y >= 10 && p.y < 90;
        if (!inside) {
          expect([p.r, p.g, p.b], [200, 60, 40], reason: '(${p.x}, ${p.y})');
        } else if (p.r > 128) {
          white++;
        } else {
          expect(p.g, p.r, reason: 'inside pixels are grey-scale');
        }
      }
      expect(white, greaterThan(20));

      final tiny = img.decodePng(redact(solidImage(50, 50),
          [MaskRegion(left: 0, top: 0, width: 0.2, height: 0.2)], label: 'MASKED'))!;
      for (var y = 0; y < 10; y++) {
        for (var x = 0; x < 10; x++) {
          expect(tiny.getPixel(x, y).r, 0, reason: 'label skipped in a box too small for it');
        }
      }
    });

    test('accepts JPEG input and applies EXIF orientation before masking', () {
      final src = img.Image(width: 40, height: 20);
      img.fill(src, color: img.ColorRgb8(255, 255, 255));
      src.exif.imageIfd.orientation = 6; // rotate 90 deg clockwise for display
      src.exif.imageIfd['Model'] = 'LeakyPhone';
      final out = img.decodePng(redact(img.encodeJpg(src),
          [MaskRegion(left: 0, top: 0, width: 1, height: 0.5)]))!;
      expect([out.width, out.height], [20, 40]);
      expect(out.getPixel(10, 5).r, 0);
      expect(out.getPixel(10, 30).r, greaterThan(240));
      expect(out.exif.isEmpty, isTrue, reason: 'metadata stripped');
    });

    test('corrupt or unsupported bytes throw FormatException', () {
      final truncated = solidImage(50, 50).sublist(0, 60);
      for (final bad in [Uint8List(0), Uint8List.fromList(List.filled(64, 7)), truncated]) {
        expect(
          () => redact(bad, const []),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', 'Unsupported or corrupt image')),
        );
      }
    });
  });

  group('burnWatermark', () {
    final mark = watermarkText(purpose);

    int changedPixels(img.Image out, int r, int g, int b, {int threshold = 40}) =>
        out.where((p) => (p.r - r).abs() + (p.g - g).abs() + (p.b - b).abs() > threshold).length;

    test('returns a same-size JPEG with visible text on a light background', () {
      final bytes = burnWatermark(solidImage(400, 300, r: 255, g: 255, b: 255), mark);
      expect(bytes.sublist(0, 2), [0xFF, 0xD8], reason: 'JPEG SOI marker');
      final out = img.decodeJpg(bytes)!;
      expect([out.width, out.height], [400, 300]);
      expect(out.where((p) => p.r < 200).length, greaterThan(1000), reason: 'dark ink visible');
    });

    test('halo keeps it visible on a dark background', () {
      final out = img.decodeJpg(burnWatermark(solidImage(400, 300, r: 0, g: 0, b: 0), mark))!;
      expect(out.where((p) => p.r > 50).length, greaterThan(1000));
    });

    test('tiles across the whole image', () {
      final out = img.decodeJpg(burnWatermark(solidImage(400, 300, r: 255, g: 255, b: 255), mark))!;
      for (final (x0, y0) in [(0, 0), (200, 0), (0, 150), (200, 150)]) {
        final quadrant = img.copyCrop(out, x: x0, y: y0, width: 200, height: 150);
        expect(changedPixels(quadrant, 255, 255, 255), greaterThan(300), reason: 'quadrant ($x0, $y0)');
      }
    });

    test('stays visible over transparent areas', () {
      final src = img.Image(width: 400, height: 300, numChannels: 4);
      for (final p in src) {
        p
          ..r = 255
          ..g = 255
          ..b = 255
          ..a = p.x < 200 ? 255 : 0;
      }
      final out = img.decodeJpg(burnWatermark(img.encodePng(src), mark))!;
      final transparentHalf = img.copyCrop(out, x: 200, y: 0, width: 200, height: 300);
      expect(changedPixels(transparentHalf, 255, 255, 255), greaterThan(300));
    });

    test('higher opacity changes pixels more strongly', () {
      num totalDiff(double opacity) => img
          .decodeJpg(burnWatermark(solidImage(300, 200, r: 255, g: 255, b: 255), mark, opacity: opacity))!
          .fold<num>(0, (sum, p) => sum + (255 - p.r));
      expect(totalDiff(0.9), greaterThan(totalDiff(0.2) * 2));
    });

    test('downscales to 1600 px on the long edge, keeping aspect', () {
      final wide = img.decodeJpg(burnWatermark(solidImage(2000, 1000, jpeg: true), mark))!;
      expect([wide.width, wide.height], [1600, 800]);
      final tall = img.decodeJpg(burnWatermark(solidImage(900, 2400, jpeg: true), mark))!;
      expect([tall.width, tall.height], [600, 1600]);
      final edge = img.decodeJpg(burnWatermark(solidImage(1600, 1200, jpeg: true), mark))!;
      expect([edge.width, edge.height], [1600, 1200]);
    });

    test('validates opacity and text', () {
      final bytes = solidImage(20, 20);
      for (final bad in [0.0, -0.1, 1.01, double.nan]) {
        expect(() => burnWatermark(bytes, mark, opacity: bad), throwsArgumentError, reason: '$bad');
      }
      expect(burnWatermark(bytes, mark, opacity: 1), isNotEmpty);
      expect(() => burnWatermark(bytes, '   '), throwsArgumentError);
    });

    test('corrupt bytes throw FormatException', () {
      expect(
        () => burnWatermark(Uint8List.fromList([1, 2, 3, 4, 5]), mark),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', 'Unsupported or corrupt image')),
      );
    });
  });

  group('metadata', () {
    test('EXIF, ICC and PNG text never reach any output', () async {
      img.Image tagged() {
        final image = img.Image(width: 64, height: 48);
        img.fill(image, color: img.ColorRgb8(180, 180, 180));
        image.exif.imageIfd['Model'] = 'LeakyPhone';
        image.iccProfile = img.IccProfile(
            'LeakyPhone', img.IccProfileCompression.none, Uint8List.fromList(latin1.encode('LeakyPhone display')));
        image.textData = {'Comment': 'LeakyPhone owner note'};
        return image;
      }

      bool leaks(Uint8List bytes) => latin1.decode(bytes).contains('LeakyPhone');
      final png = img.encodePng(tagged());
      final jpeg = img.encodeJpg(tagged());
      expect(leaks(png) && leaks(jpeg), isTrue, reason: 'fixtures really carry the metadata');

      final redacted = redact(png, const []);
      final burned = burnWatermark(jpeg, 'X');
      expect(leaks(redacted), isFalse);
      expect(leaks(burned), isFalse);
      final pngOut = img.decodePng(redacted)!;
      expect([pngOut.iccProfile, pngOut.textData, pngOut.exif.isEmpty], [null, null, true]);
      final jpegOut = img.decodeJpg(burned)!;
      expect([jpegOut.iccProfile, jpegOut.exif.isEmpty], [null, true]);

      final pdf = await buildKycPack(
        profile: profile,
        purpose: purpose,
        documents: [
          IdDocumentInput(type: IdDocumentType.officeId, label: 'Office ID', bytes: jpeg),
          IdDocumentInput(type: IdDocumentType.passport, label: 'Passport', bytes: png),
        ],
        generatedAt: DateTime.utc(2026, 11, 28),
      );
      expect(leaks(pdf), isFalse);
    });
  });

  group('buildKycPack', () {
    final generatedAt = DateTime.utc(2026, 11, 28, 10, 30);
    List<IdDocumentInput> docs() => [
          IdDocumentInput(
            type: IdDocumentType.aadhaar,
            label: 'Aadhaar (front)',
            bytes: solidImage(640, 400, r: 240, g: 240, b: 230),
          ),
          IdDocumentInput(
            type: IdDocumentType.pan,
            label: 'PAN card',
            bytes: solidImage(600, 380, r: 210, g: 230, b: 250, jpeg: true),
            maskRegions: [MaskRegion(left: 0.6, top: 0.1, width: 0.3, height: 0.4)],
          ),
        ];

    test('returns a valid PDF for an Aadhaar (masked) + PAN pack', () async {
      final pdf = await buildKycPack(profile: profile, purpose: purpose, documents: docs(), generatedAt: generatedAt);
      expect(isValidPdf(pdf), isTrue);
    });

    test('embeds only processed images: downscaled, masked, fingerprinted, no original bytes', () async {
      // Aadhaar 1800x1125 (-> 1600x1000) with a green "number" band filling
      // MaskRegion.aadhaarNumberDefault (0.2, 0.68, 0.6, 0.18) in source pixels.
      final aadhaarSrc = img.Image(width: 1800, height: 1125);
      img.fill(aadhaarSrc, color: img.ColorRgb8(240, 240, 230));
      img.fillRect(aadhaarSrc, x1: 360, y1: 765, x2: 1439, y2: 967, color: img.ColorRgb8(0, 160, 0));
      final aadhaarBytes = img.encodePng(aadhaarSrc);
      // PAN 600x380: random noise (unique JPEG bytes) with a red patch exactly under a custom mask.
      final rnd = math.Random(3);
      final panSrc = img.Image(width: 600, height: 380);
      for (final p in panSrc) {
        p
          ..r = rnd.nextInt(256)
          ..g = rnd.nextInt(256)
          ..b = rnd.nextInt(256);
      }
      img.fillRect(panSrc, x1: 360, y1: 38, x2: 539, y2: 189, color: img.ColorRgb8(255, 0, 0));
      final panBytes = img.encodeJpg(panSrc, quality: 95);

      final pdf = await buildKycPack(
        profile: profile,
        purpose: purpose,
        documents: [
          IdDocumentInput(type: IdDocumentType.aadhaar, label: 'Aadhaar (front)', bytes: aadhaarBytes),
          IdDocumentInput(
            type: IdDocumentType.pan,
            label: 'PAN card',
            bytes: panBytes,
            maskRegions: [MaskRegion(left: 0.6, top: 0.1, width: 0.3, height: 0.4)],
          ),
        ],
        generatedAt: generatedAt,
      );

      expect(RegExp(r'/Type\s*/Page(?![a-zA-Z])').allMatches(latin1.decode(pdf)).length, 3, reason: 'card + 2 docs');
      for (final original in [aadhaarBytes, panBytes]) {
        for (final at in [0, original.length ~/ 3, original.length ~/ 2, original.length - 64]) {
          expect(containsBytes(pdf, original.sublist(at, at + 64)), isFalse, reason: 'original bytes at $at');
        }
      }

      final jpegs = pdfJpegs(pdf);
      expect(jpegs, hasLength(2));
      final decoded = [for (final j in jpegs) img.decodeJpg(j)!];
      final aadhaar = decoded.singleWhere((i) => i.width == 1600);
      final pan = decoded.singleWhere((i) => i.width == 600);
      expect([aadhaar.width, aadhaar.height, pan.width, pan.height], [1600, 1000, 600, 380]);

      bool isGreen(img.Pixel p) => p.g > 100 && p.g - p.r > 60 && p.g - p.b > 60;
      bool isRed(img.Pixel p) => p.r > 150 && p.r - p.g > 100 && p.r - p.b > 100;
      // Number box in the 1600x1000 output: x 320..1280, y 680..860; first 8 digits end at x 960.
      final first8 = img.copyCrop(aadhaar, x: 326, y: 686, width: 628, height: 168);
      final last4 = img.copyCrop(aadhaar, x: 966, y: 686, width: 308, height: 168);
      expect(first8.where(isGreen), isEmpty, reason: 'first 8 digits masked');
      expect(last4.where(isGreen).length / (308 * 168), greaterThan(0.9), reason: 'last 4 digits visible');
      final panMasked = img.copyCrop(pan, x: 364, y: 42, width: 172, height: 144);
      expect(panMasked.where(isRed), isEmpty, reason: 'custom PAN region masked');

      final pages = pdfPageContents(pdf);
      expect(pages, hasLength(3));
      for (final page in pages) {
        expect('(REUSE)'.allMatches(page).length, greaterThanOrEqualTo(10), reason: 'footer + vector overlay');
      }
      final card = pages.singleWhere((p) => p.contains('(Verified)'));
      for (final word in ['(Renter)', '(Card)', '(Shared)', '(unauthorised.)', '(A-1203,)', '(Rao)', '(Priya)']) {
        expect(card, contains(word));
      }
      for (final jpeg in jpegs) {
        final hex = sha256.convert(jpeg).toString();
        for (var i = 0; i < 64; i += 8) {
          expect(card, contains('(${hex.substring(i, i + 8)})'), reason: 'fingerprint printed on the card');
        }
      }
    });

    test('works with a minimal profile and no documents', () async {
      final pdf = await buildKycPack(
        profile: const RenterProfile(
            fullName: 'A', phone: '1', email: 'a@b.c', employer: 'E', designation: 'D', currentAddress: 'X'),
        purpose: purpose,
        documents: const [],
        generatedAt: generatedAt,
      );
      expect(isValidPdf(pdf), isTrue);
    });

    test('a pack valid until the generation day itself is allowed', () async {
      final pdf = await buildKycPack(
          profile: profile, purpose: purpose, documents: const [], generatedAt: DateTime(2026, 12, 31, 23, 59));
      expect(isValidPdf(pdf), isTrue);
    });

    test('rejects an expired purpose and blank flat/recipient', () async {
      await expectLater(
        buildKycPack(profile: profile, purpose: purpose, documents: const [], generatedAt: DateTime(2027, 1, 1)),
        throwsArgumentError,
      );
      for (final bad in [
        PassportPurpose(flatLabel: ' ', recipient: 'Owner', validUntil: DateTime(2026, 12, 31)),
        PassportPurpose(flatLabel: 'A-1', recipient: '', validUntil: DateTime(2026, 12, 31)),
      ]) {
        await expectLater(buildKycPack(profile: profile, purpose: bad, documents: const [], generatedAt: generatedAt),
            throwsArgumentError);
      }
    });

    test('a corrupt document fails with its label as the source', () async {
      await expectLater(
        buildKycPack(
          profile: profile,
          purpose: purpose,
          documents: [IdDocumentInput(type: IdDocumentType.other, label: 'Office ID', bytes: Uint8List(10))],
          generatedAt: generatedAt,
        ),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', 'Unsupported or corrupt image')
            .having((e) => e.source, 'source', 'Office ID')),
      );
    });
  });
}
