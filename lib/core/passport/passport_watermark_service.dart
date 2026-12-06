/// Watermarked Tenant Passport: a purpose-bound, redacted, watermarked KYC pack
/// built entirely on-device, so ID copies handed to brokers/landlords cannot be
/// quietly reused for anything else.
///
/// Pipeline per ID image: decode (EXIF orientation applied, transparency
/// flattened onto white, all metadata such as GPS stripped) -> downscale to <= 1600 px on the long edge -> solid
/// black redaction boxes -> diagonal repeating watermark burned into the pixels
/// -> JPEG q85 -> SHA-256 fingerprint. Masking and watermark live in the pixels,
/// so extracting the image from the PDF never reveals the original.
///
/// Image work is synchronous and CPU-bound (roughly a second per phone photo on
/// a mid-range device); call [buildKycPack] off the UI thread where possible.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../common/pdf_kit.dart';

/// Kind of identity document enclosed in a KYC pack. Serialize by [name].
enum IdDocumentType {
  aadhaar('Aadhaar card'),
  pan('PAN card'),
  officeId('Office ID card'),
  passport('Passport'),
  drivingLicence('Driving licence'),
  other('Other ID document');

  const IdDocumentType(this.label);

  /// Human-readable label for UI and PDFs.
  final String label;
}

/// The renter's self-declared details printed on the "Verified Renter Card".
class RenterProfile {
  const RenterProfile({
    required this.fullName,
    required this.phone,
    required this.email,
    required this.employer,
    required this.designation,
    required this.currentAddress,
    this.permanentAddress,
    this.monthlyIncomeBand,
    this.emergencyContactName,
    this.emergencyContactPhone,
  });

  final String fullName;
  final String phone;
  final String email;
  final String employer;
  final String designation;
  final String currentAddress;

  /// Omitted from the card when null.
  final String? permanentAddress;

  /// A band rather than an exact figure, e.g. "Rs. 1-1.5 lakh". Omitted when null.
  final String? monthlyIncomeBand;
  final String? emergencyContactName;
  final String? emergencyContactPhone;

  factory RenterProfile.fromJson(Map<String, dynamic> json) => RenterProfile(
        fullName: json['fullName'] as String,
        phone: json['phone'] as String,
        email: json['email'] as String,
        employer: json['employer'] as String,
        designation: json['designation'] as String,
        currentAddress: json['currentAddress'] as String,
        permanentAddress: json['permanentAddress'] as String?,
        monthlyIncomeBand: json['monthlyIncomeBand'] as String?,
        emergencyContactName: json['emergencyContactName'] as String?,
        emergencyContactPhone: json['emergencyContactPhone'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'fullName': fullName,
        'phone': phone,
        'email': email,
        'employer': employer,
        'designation': designation,
        'currentAddress': currentAddress,
        'permanentAddress': permanentAddress,
        'monthlyIncomeBand': monthlyIncomeBand,
        'emergencyContactName': emergencyContactName,
        'emergencyContactPhone': emergencyContactPhone,
      };
}

/// What the pack may be used for: one flat, one recipient, until one date.
class PassportPurpose {
  const PassportPurpose({
    required this.flatLabel,
    required this.recipient,
    required this.validUntil,
  });

  /// Flat / tower, e.g. "A-1203, Tower A".
  final String flatLabel;

  /// Who receives the pack, e.g. "Owner Mr. Rao / Broker".
  final String recipient;

  /// Last day (inclusive) the pack may be relied on. Only the date part is used.
  final DateTime validUntil;

  factory PassportPurpose.fromJson(Map<String, dynamic> json) => PassportPurpose(
        flatLabel: json['flatLabel'] as String,
        recipient: json['recipient'] as String,
        validUntil: DateTime.parse(json['validUntil'] as String),
      );

  Map<String, dynamic> toJson() => {
        'flatLabel': flatLabel,
        'recipient': recipient,
        'validUntil': validUntil.toIso8601String(),
      };
}

/// The watermark sentence, e.g.
/// `FOR FLAT VERIFICATION ONLY — A-1203, Tower A — VALID UNTIL 31 Dec 2026 — DO NOT REUSE`.
///
/// Contains em dashes; [pdfSafe] turns them into " - " for PDFs and pixel burn-in.
String watermarkText(PassportPurpose purpose) =>
    'FOR FLAT VERIFICATION ONLY — ${purpose.flatLabel.trim()} — '
    'VALID UNTIL ${fmtDate(purpose.validUntil)} — DO NOT REUSE';

/// A rectangle to black out, as fractions (0..1) of the image width/height, so
/// it survives any resize. Construction clamps it inside the image.
class MaskRegion {
  const MaskRegion._(this.left, this.top, this.width, this.height);

  /// Clamps [left]/[top] to 0..1 and [width]/[height] so the box ends inside
  /// the image (negative sizes become 0, an empty no-op region).
  /// Throws [ArgumentError] for NaN or infinite values.
  factory MaskRegion({
    required double left,
    required double top,
    required double width,
    required double height,
  }) {
    for (final (name, value) in [
      ('left', left),
      ('top', top),
      ('width', width),
      ('height', height),
    ]) {
      if (!value.isFinite) {
        throw ArgumentError.value(value, name, 'must be a finite fraction');
      }
    }
    final l = left.clamp(0.0, 1.0);
    final t = top.clamp(0.0, 1.0);
    return MaskRegion._(l, t, width.clamp(0.0, 1.0 - l), height.clamp(0.0, 1.0 - t));
  }

  /// Guided box over the 12-digit number on an Aadhaar card front (bottom
  /// centre). Limitation: fixed layout guess; the UI should let the user nudge it.
  static const aadhaarNumberDefault = MaskRegion._(0.2, 0.68, 0.6, 0.18);

  /// Left two-thirds of [aadhaarNumberDefault]: hides the first 8 digits and
  /// leaves the last 4 readable (UIDAI "masked Aadhaar" convention).
  static const aadhaarFirst8Default = MaskRegion._(0.2, 0.68, 0.6 * 2 / 3, 0.18);

  final double left;
  final double top;
  final double width;
  final double height;

  /// Values pass through the clamping constructor.
  factory MaskRegion.fromJson(Map<String, dynamic> json) => MaskRegion(
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
      );

  Map<String, dynamic> toJson() =>
      {'left': left, 'top': top, 'width': width, 'height': height};

  @override
  bool operator ==(Object other) =>
      other is MaskRegion &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'MaskRegion(left: $left, top: $top, width: $width, height: $height)';
}

/// One ID image to enclose in the pack.
class IdDocumentInput {
  const IdDocumentInput({
    required this.type,
    required this.label,
    required this.bytes,
    this.maskRegions = const [],
    this.maskAadhaar = true,
  });

  final IdDocumentType type;

  /// Shown in the PDF, e.g. "Aadhaar (front)".
  final String label;

  /// Encoded image (JPEG, PNG, WebP, ...).
  final Uint8List bytes;

  /// User-drawn boxes to black out.
  final List<MaskRegion> maskRegions;

  /// For [IdDocumentType.aadhaar] only: also black out the first 8 digits
  /// using [MaskRegion.aadhaarFirst8Default]. Ignored for other types.
  final bool maskAadhaar;

  /// True when the Aadhaar default mask will be applied.
  bool get masksAadhaarNumber => maskAadhaar && type == IdDocumentType.aadhaar;

  /// Every region that will be blacked out (custom + Aadhaar default).
  List<MaskRegion> get effectiveMaskRegions => [
        ...maskRegions,
        if (masksAadhaarNumber) MaskRegion.aadhaarFirst8Default,
      ];
}

// ---------------------------------------------------------------------------
// Text helpers
// ---------------------------------------------------------------------------

final _aadhaarSeparators = RegExp(r'[\s-]');
final _twelveDigits = RegExp(r'^[0-9]{12}$');
final _digitsOnly = RegExp(r'^[0-9]+$');
final _panPattern = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$');

/// Digits of [input] with spaces/dashes removed, or null unless exactly 12.
String? _aadhaarDigits(String input) {
  final digits = input.replaceAll(_aadhaarSeparators, '');
  return _twelveDigits.hasMatch(digits) ? digits : null;
}

/// Masks all but the last 4 digits: `'2341 2341 2346'` -> `'XXXX XXXX 2346'`.
/// Accepts spaces/dashes; throws [ArgumentError] unless exactly 12 digits.
/// Does not check the Verhoeff checksum (see [isValidAadhaar]).
String maskAadhaarNumber(String aadhaar) {
  final digits = _aadhaarDigits(aadhaar);
  if (digits == null) {
    throw ArgumentError.value(aadhaar, 'aadhaar', 'must contain exactly 12 digits');
  }
  return 'XXXX XXXX ${digits.substring(8)}';
}

/// True for a well-formed Aadhaar number: 12 digits (spaces/dashes allowed),
/// first digit 2-9, valid Verhoeff check digit.
bool isValidAadhaar(String aadhaar) {
  final digits = _aadhaarDigits(aadhaar);
  if (digits == null || digits.codeUnitAt(0) < 0x32) return false; // '0'/'1'
  return _verhoeffChecksum(digits, checkDigitPresent: true) == 0;
}

/// Verhoeff check digit (0-9) to append to [digits] (ASCII digits only;
/// throws [ArgumentError] otherwise). Appending it to 11 digits starting 2-9
/// yields a number [isValidAadhaar] accepts.
int verhoeffCheckDigit(String digits) {
  if (!_digitsOnly.hasMatch(digits)) {
    throw ArgumentError.value(digits, 'digits', 'must be one or more digits 0-9');
  }
  return _verhoeffInv[_verhoeffChecksum(digits, checkDigitPresent: false)];
}

/// Runs the Verhoeff dihedral-group walk right-to-left. With the check digit
/// present a valid number yields 0; without it, positions shift by one.
int _verhoeffChecksum(String digits, {required bool checkDigitPresent}) {
  final shift = checkDigitPresent ? 0 : 1;
  var c = 0;
  for (var i = 0; i < digits.length; i++) {
    final digit = digits.codeUnitAt(digits.length - 1 - i) - 0x30;
    c = _verhoeffD[c][_verhoeffP[(i + shift) % 8][digit]];
  }
  return c;
}

/// Multiplication table of the dihedral group D5.
const _verhoeffD = [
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

/// Position-dependent permutation table.
const _verhoeffP = [
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
  [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
  [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
  [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
  [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
  [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
  [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
  [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
];

/// Multiplicative inverses in D5.
const _verhoeffInv = [0, 4, 3, 2, 1, 5, 6, 7, 8, 9];

/// True for the PAN format `AAAAA9999A` (case-insensitive, surrounding
/// whitespace ignored). Format only; the holder-type letter is not checked.
bool isValidPan(String pan) => _panPattern.hasMatch(pan.trim().toUpperCase());

/// Masks the letters and keeps the 4-digit sequence number:
/// `'ABCDE1234F'` -> `'XXXXX1234X'`. Throws [ArgumentError] if not a valid PAN.
String maskPan(String pan) {
  if (!isValidPan(pan)) {
    throw ArgumentError.value(pan, 'pan', 'is not a valid PAN (AAAAA9999A)');
  }
  return 'XXXXX${pan.trim().substring(5, 9)}X';
}

// ---------------------------------------------------------------------------
// Pixel operations
// ---------------------------------------------------------------------------

const _maxImageEdge = 1600;
const _jpegQuality = 85;
const _defaultOpacity = 0.35;
final _black = img.ColorRgba8(0, 0, 0, 255);
final _white = img.ColorRgba8(255, 255, 255, 255);
final _ink = img.ColorRgba8(24, 24, 24, 255);

/// Blacks out [regions] and returns a PNG of the same dimensions.
///
/// Boxes are rounded outward to whole pixels (never under-masks). With
/// [label], a small white caption (e.g. 'MASKED') is centred in each box that
/// is large enough. The output is opaque RGB (transparency composited onto
/// white, so colour hidden under alpha cannot leak) with no EXIF, ICC or PNG
/// text metadata, and only the first frame of animated input. Throws
/// `FormatException('Unsupported or corrupt image')` if [imageBytes] cannot be decoded.
Uint8List redact(Uint8List imageBytes, List<MaskRegion> regions, {String? label}) {
  final image = _decode(imageBytes);
  _paintRedactions(image, regions, label: label);
  return img.encodePng(image, singleFrame: true);
}

/// Burns [text] into the pixels as high-contrast diagonal (-30 deg) repeating
/// lines covering the whole image, and returns a JPEG (quality 85).
///
/// Inputs longer than 1600 px on the long edge are first downscaled to exactly
/// 1600 px (aspect kept); input is decoded and cleaned exactly as for [redact].
/// Text goes through [pdfSafe] (em dash -> '-') because
/// the bitmap font is ASCII only. [opacity] must be in (0, 1]; [text] must not
/// be blank ([ArgumentError]). Throws
/// `FormatException('Unsupported or corrupt image')` if [imageBytes] cannot be decoded.
Uint8List burnWatermark(Uint8List imageBytes, String text, {double opacity = _defaultOpacity}) {
  if (!(opacity > 0 && opacity <= 1)) {
    throw ArgumentError.value(opacity, 'opacity', 'must be in (0, 1]');
  }
  if (pdfSafe(text).trim().isEmpty) {
    throw ArgumentError.value(text, 'text', 'must not be blank');
  }
  final image = _fitLongEdge(_decode(imageBytes));
  _paintWatermark(image, text, opacity);
  return img.encodeJpg(image, quality: _jpegQuality);
}

/// Decodes the first frame, applies EXIF orientation (so mask fractions match
/// what the user saw) and returns opaque 8-bit RGB with all metadata (EXIF/GPS,
/// ICC profile, PNG text) dropped so none of it reaches the recipient.
///
/// Only copies when it must: a plain RGB JPEG without rotation is used as
/// decoded, so a phone photo costs one full-resolution buffer, not three.
img.Image _decode(Uint8List bytes, {Object? source}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes, frame: 0);
  } catch (_) {
    decoded = null; // truncated/corrupt data throws from inside the decoders
  }
  if (decoded == null || decoded.width == 0 || decoded.height == 0) {
    throw FormatException('Unsupported or corrupt image', source);
  }
  final orientation = decoded.exif.imageIfd.orientation ?? 1;
  final oriented = orientation == 1 ? decoded : img.bakeOrientation(decoded);
  return _opaqueRgb(oriented)
    ..exif = img.ExifData()
    ..textData = null
    ..iccProfile = null;
}

/// [image] as 8-bit RGB, compositing any transparency onto white. Pixels hidden
/// by alpha still carry colour, which would survive in a PNG (readable once
/// alpha is dropped), and the JPEG encoder would erase a watermark drawn there.
img.Image _opaqueRgb(img.Image image) {
  if (image.format == img.Format.uint8 && image.numChannels == 3 && !image.hasPalette) {
    return image;
  }
  if (!image.hasAlpha) return image.convert(format: img.Format.uint8, numChannels: 3);
  final rgba = image.convert(format: img.Format.uint8, numChannels: 4);
  final rgb = img.Image(width: rgba.width, height: rgba.height);
  for (final p in rgba) {
    final a = p.a / 255;
    final paper = 255 - p.a; // white weighted by (1 - a)
    rgb.setPixelRgb(
        p.x, p.y, (p.r * a + paper).round(), (p.g * a + paper).round(), (p.b * a + paper).round());
  }
  return rgb;
}

img.Image _fitLongEdge(img.Image image) {
  if (math.max(image.width, image.height) <= _maxImageEdge) return image;
  return image.width >= image.height
      ? img.copyResize(image, width: _maxImageEdge, interpolation: img.Interpolation.average)
      : img.copyResize(image, height: _maxImageEdge, interpolation: img.Interpolation.average);
}

void _paintRedactions(img.Image image, List<MaskRegion> regions, {String? label}) {
  for (final r in regions) {
    if (r.width == 0 || r.height == 0) continue;
    final x1 = (r.left * image.width).floor();
    final y1 = (r.top * image.height).floor();
    final x2 = math.min(image.width, ((r.left + r.width) * image.width).ceil());
    final y2 = math.min(image.height, ((r.top + r.height) * image.height).ceil());
    if (x2 <= x1 || y2 <= y1) continue;
    img.fillRect(image, x1: x1, y1: y1, x2: x2 - 1, y2: y2 - 1, color: _black);
    if (label != null) _drawLabel(image, pdfSafe(label), x1, y1, x2 - x1, y2 - y1);
  }
}

/// Centres [label] in the box; skipped when the box is too small to hold it.
void _drawLabel(img.Image image, String label, int x, int y, int w, int h) {
  final font = img.arial14;
  final textWidth = _textWidth(font, label);
  if (textWidth + 4 > w || font.lineHeight + 2 > h) return;
  img.drawString(image, label,
      font: font,
      x: x + (w - textWidth) ~/ 2,
      y: y + (h - font.lineHeight) ~/ 2,
      color: _white);
}

int _textWidth(img.BitmapFont font, String text) => text.runes
    .fold(0, (sum, rune) => sum + font.characterXAdvance(String.fromCharCode(rune)));

/// Renders one line of text once (dark ink + light halo, so it reads on any
/// background), then maps every image pixel into that line's rotated,
/// periodically repeated frame and alpha-blends it. One pass over the image,
/// no per-tile rotation or compositing.
void _paintWatermark(img.Image image, String text, double opacity) {
  final line = pdfSafe(text);
  final longEdge = math.max(image.width, image.height);
  // Limitation: three fixed bitmap sizes; bundle a scalable font if finer steps matter.
  final font = longEdge <= 600
      ? img.arial14
      : longEdge <= 1100
          ? img.arial24
          : img.arial48;

  const halo = 2;
  final tile = img.Image(
    width: _textWidth(font, line) + 2 * halo,
    height: font.lineHeight + 2 * halo,
    numChannels: 4,
  );
  for (var dx = -halo; dx <= halo; dx += halo) {
    for (var dy = -halo; dy <= halo; dy += halo) {
      if (dx == 0 && dy == 0) continue;
      img.drawString(tile, line, font: font, x: halo + dx, y: halo + dy, color: _white);
    }
  }
  img.drawString(tile, line, font: font, x: halo, y: halo, color: _ink);

  final tileW = tile.width;
  final tileH = tile.height;
  final alpha = Uint8List(tileW * tileH);
  final tone = Uint8List(tileW * tileH);
  for (final p in tile) {
    final i = p.y * tileW + p.x;
    alpha[i] = p.a.toInt();
    tone[i] = p.r.toInt();
  }

  const angle = 30 * math.pi / 180; // text rises left-to-right (-30 deg on screen)
  final cosA = math.cos(angle);
  final sinA = math.sin(angle);
  final periodX = tileW + font.lineHeight * 2.0; // gap between repeats on a line
  final periodY = tileH * 3.0; // distance between lines
  for (final p in image) {
    final u = p.x * cosA - p.y * sinA; // along the text baseline
    final v = p.x * sinA + p.y * cosA; // across lines
    final row = (v / periodY).floor();
    final tx = ((u + (row.isOdd ? periodX / 2 : 0)) % periodX).floor();
    final ty = (v - row * periodY).floor();
    if (tx >= tileW || ty >= tileH) continue;
    final i = ty * tileW + tx;
    if (alpha[i] == 0) continue;
    final a = alpha[i] / 255 * opacity;
    final t = tone[i];
    p
      ..r = (p.r + (t - p.r) * a).round()
      ..g = (p.g + (t - p.g) * a).round()
      ..b = (p.b + (t - p.b) * a).round();
  }
}

// ---------------------------------------------------------------------------
// KYC pack PDF
// ---------------------------------------------------------------------------

typedef _ProcessedDoc = ({IdDocumentInput input, Uint8List jpeg, String fingerprint});

/// Builds the purpose-bound KYC pack PDF entirely in memory.
///
/// Page 1 "Verified Renter Card": purpose statement, [profile], purpose and
/// validity, enclosed-document list and the SHA-256 fingerprint of each
/// processed image exactly as embedded. Then one page per document: the image
/// after redaction ([IdDocumentInput.effectiveMaskRegions], labelled 'MASKED')
/// and pixel watermark burn-in (as [burnWatermark] at default opacity). Every
/// page also carries a vector diagonal watermark overlay and repeats
/// [watermarkText] in its footer.
///
/// Throws [ArgumentError] if the flat label or recipient is blank or
/// `purpose.validUntil` falls before the [generatedAt] date (default now), and
/// `FormatException('Unsupported or corrupt image', label)` for an
/// undecodable document (the source names the document's label).
Future<Uint8List> buildKycPack({
  required RenterProfile profile,
  required PassportPurpose purpose,
  required List<IdDocumentInput> documents,
  DateTime? generatedAt,
}) async {
  final at = generatedAt ?? DateTime.now();
  if (purpose.flatLabel.trim().isEmpty) {
    throw ArgumentError.value(purpose.flatLabel, 'purpose.flatLabel', 'must not be blank');
  }
  if (purpose.recipient.trim().isEmpty) {
    throw ArgumentError.value(purpose.recipient, 'purpose.recipient', 'must not be blank');
  }
  final validDay = DateTime(purpose.validUntil.year, purpose.validUntil.month, purpose.validUntil.day);
  if (validDay.isBefore(DateTime(at.year, at.month, at.day))) {
    throw ArgumentError.value(
        purpose.validUntil, 'purpose.validUntil', 'must not be before the generation date');
  }

  final mark = watermarkText(purpose);
  final processed = [for (final d in documents) _processDocument(d, mark)];

  final theme = pw.PageTheme(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(32),
    buildForeground: (_) => _vectorWatermark(mark),
  );
  final doc = pw.Document(
    title: pdfSafe('KYC pack - ${purpose.flatLabel}'),
    subject: pdfSafe(mark),
    author: 'RentShield',
    creator: 'RentShield',
  );
  doc.addPage(pw.MultiPage(
    pageTheme: theme,
    footer: (ctx) => _footer(ctx, mark),
    build: (_) => _renterCard(profile, purpose, processed, at),
  ));
  for (var i = 0; i < processed.length; i++) {
    doc.addPage(pw.Page(
      pageTheme: theme,
      build: (ctx) => _documentPage(ctx, processed[i], i + 1, processed.length, mark, at),
    ));
  }
  return doc.save();
}

_ProcessedDoc _processDocument(IdDocumentInput doc, String mark) {
  final image = _fitLongEdge(_decode(doc.bytes, source: doc.label));
  _paintRedactions(image, doc.effectiveMaskRegions, label: 'MASKED');
  _paintWatermark(image, mark, _defaultOpacity);
  final jpeg = img.encodeJpg(image, quality: _jpegQuality);
  return (input: doc, jpeg: jpeg, fingerprint: sha256.convert(jpeg).toString());
}

List<pw.Widget> _renterCard(
  RenterProfile profile,
  PassportPurpose purpose,
  List<_ProcessedDoc> docs,
  DateTime at,
) {
  final validUntil = fmtDate(purpose.validUntil);
  return [
    pdfHeader('Verified Renter Card',
        subtitle: 'Purpose-bound KYC pack for ${purpose.flatLabel}', generatedAt: at),
    pw.Container(
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: PdfBrand.accent,
        border: pw.Border.all(color: PdfBrand.red, width: 1),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            pdfSafe('Shared only for verification of ${purpose.flatLabel}; '
                'any other use is unauthorised.'),
            style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfBrand.red),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            pdfSafe('Shared with ${purpose.recipient}. Valid until $validUntil. '
                'Do not copy, forward or retain these documents after that date.'),
            style: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ),
    ),
    pdfSection('Renter'),
    pdfKeyValues([
      MapEntry('Full name', profile.fullName),
      MapEntry('Phone', profile.phone),
      MapEntry('Email', profile.email),
      MapEntry('Employer', profile.employer),
      MapEntry('Designation', profile.designation),
      MapEntry('Current address', profile.currentAddress),
      if (profile.permanentAddress != null) MapEntry('Permanent address', profile.permanentAddress!),
      if (profile.monthlyIncomeBand != null) MapEntry('Monthly income band', profile.monthlyIncomeBand!),
      if (profile.emergencyContactName != null || profile.emergencyContactPhone != null)
        MapEntry(
          'Emergency contact',
          [profile.emergencyContactName, profile.emergencyContactPhone].whereType<String>().join(', '),
        ),
    ]),
    pdfSection('Purpose'),
    pdfKeyValues([
      MapEntry('Flat', purpose.flatLabel),
      MapEntry('Shared with', purpose.recipient),
      MapEntry('Valid until', validUntil),
      MapEntry('Generated', fmtDateTimeUtc(at)),
    ]),
    pdfSection('Enclosed documents'),
    if (docs.isEmpty)
      pw.Text('No ID documents enclosed.', style: const pw.TextStyle(fontSize: 9))
    else ...[
      pdfTable(['#', 'Document', 'Type', 'Masking'], [
        for (var i = 0; i < docs.length; i++)
          ['${i + 1}', docs[i].input.label, docs[i].input.type.label, _maskingSummary(docs[i].input)],
      ]),
      pdfSection('Image fingerprints (SHA-256)'),
      pw.Text(
        'Fingerprint of each watermarked image exactly as embedded in this PDF. '
        'An image that does not match has been altered.',
        style: const pw.TextStyle(fontSize: 8.5, color: PdfBrand.grey),
      ),
      pw.SizedBox(height: 4),
      pdfKeyValues([
        for (var i = 0; i < docs.length; i++)
          MapEntry('${i + 1}. ${docs[i].input.label}', _groupHex(docs[i].fingerprint)),
      ]),
    ],
  ];
}

pw.Widget _documentPage(
  pw.Context ctx,
  _ProcessedDoc page,
  int index,
  int count,
  String mark,
  DateTime at,
) =>
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pdfHeader(
          'Document $index of $count: ${page.input.label}',
          subtitle: '${page.input.type.label} - masking: ${_maskingSummary(page.input)} - '
              'watermarked for this purpose only',
          generatedAt: at,
        ),
        pw.Expanded(
          child: pw.Center(child: pw.Image(pw.MemoryImage(page.jpeg), fit: pw.BoxFit.contain)),
        ),
        pw.SizedBox(height: 6),
        _footer(ctx, mark),
      ],
    );

String _maskingSummary(IdDocumentInput doc) {
  final custom = doc.maskRegions.length;
  final parts = [
    if (doc.masksAadhaarNumber) 'Aadhaar no. first 8 digits',
    if (custom > 0) '$custom custom area${custom == 1 ? '' : 's'}',
  ];
  return parts.isEmpty ? 'none (watermark only)' : parts.join(' + ');
}

/// 64 hex chars -> 8 space-separated groups of 8, so it wraps in a table cell.
String _groupHex(String hex) =>
    [for (var i = 0; i < hex.length; i += 8) hex.substring(i, math.min(i + 8, hex.length))].join(' ');

/// Watermark sentence repeated in every page footer, above the standard footer.
pw.Widget _footer(pw.Context ctx, String mark) => pw.Column(
      children: [
        pw.Text(pdfSafe(mark),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfBrand.red)),
        pw.SizedBox(height: 2),
        pdfFooter(ctx),
      ],
    );

/// Faint diagonal vector copies of the watermark across the content area, on
/// top of everything (page foreground). Built fresh per page because pdf
/// widgets keep layout state and cannot be shared.
pw.Widget _vectorWatermark(String mark) => pw.Opacity(
      opacity: 0.14,
      child: pw.Stack(
        children: [
          for (var i = 0; i < 9; i++)
            pw.Positioned(
              left: -200,
              right: -200,
              top: -120.0 + i * 110,
              child: pw.Center(
                child: pw.Transform.rotate(
                  angle: math.pi / 6,
                  child: pw.Text(pdfSafe(mark),
                      style: pw.TextStyle(
                          fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfBrand.red)),
                ),
              ),
            ),
        ],
      ),
    );
