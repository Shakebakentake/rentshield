// Best-effort, pure-Dart text extraction from PDF bytes (e.g. a draft agreement the
// broker shared as PDF) so the Agreement Trap Scanner can run without OCR.
// No Flutter, no dart:io: compiles for web and VM.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Extracts the visible text of a PDF built from simple text operators.
///
/// Walks every `stream ... endstream` body, inflates `/FlateDecode` streams with
/// archive's [ZLibDecoder], and interprets the content-stream text operators
/// `Tj`, `TJ`, `'` and `"`. Literal strings honour the PDF escapes
/// (`\n \r \t \b \f \( \) \\`, octal `\ddd`, line continuation); hex strings are
/// decoded as UTF-16BE when they start with the `FEFF` BOM, else byte-per-char.
/// A line break is emitted on `T*`, `'`, `"`, and whenever the text baseline (y)
/// moves via `Td`/`TD`/`Tm`; any other positioning change (`ET`, a pure x move, a
/// large `TJ` kerning gap) becomes a single space, so generators that draw one
/// word per `BT ... ET` block (like package:pdf) still yield readable lines.
///
/// Never throws. Returns `''` when nothing is extractable (scanned image PDF,
/// encrypted file, unsupported filter) so the UI can fall back to OCR or paste.
///
/// Limitation: no ToUnicode/CMap support (Identity-H glyph-id fonts come out as
/// junk letters), no LZW/ASCII85/RunLength filters, no encryption, streams are
/// read in file order rather than via the page tree. Upgrade path: a proper
/// xref + page-tree walk with CMap decoding if real-world drafts need it.
String extractPdfText(Uint8List bytes) {
  final chunks = <String>[];
  try {
    for (final content in _contentStreams(bytes)) {
      final text = _ContentParser(content).run();
      if (text.trim().isNotEmpty) chunks.add(text);
    }
  } catch (_) {
    // Malformed file: keep whatever was extracted before the failure.
  }
  return _tidy(chunks.join('\n'));
}

/// Hard ceiling for a single inflated stream (guards against zip bombs).
const _maxInflatedBytes = 32 << 20;

final _lengthRe = RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)');
final _filterRe = RegExp(r'/Filter\s*(\[[^\]]*\]|/[A-Za-z0-9]+)');
final _filterNameRe = RegExp(r'/([A-Za-z0-9]+)');
final _nonContentRe = RegExp(
    r'/Subtype\s*/(Image|Type1C|CIDFontType0C|OpenType|XML)\b|/Type\s*/(XRef|ObjStm|Metadata)\b|/Length[123]\b');
final _textOpsRe = RegExp(r'\bBT\b[\s\S]*\bET\b');

/// Yields the Latin-1 decoded body of every stream that looks like page content.
Iterable<String> _contentStreams(Uint8List bytes) sync* {
  // Latin-1 maps each byte to exactly one UTF-16 unit, so offsets stay byte offsets.
  final src = latin1.decode(bytes);
  var from = 0;
  while (true) {
    final kw = src.indexOf('stream', from);
    if (kw < 0) return;
    from = kw + 6;
    if (kw >= 3 && src.startsWith('end', kw - 3)) continue;
    var start = kw + 6;
    if (start < src.length && src.codeUnitAt(start) == 0x0D) start++;
    if (start < src.length && src.codeUnitAt(start) == 0x0A) start++;
    if (start == kw + 6) continue; // not followed by EOL: "stream" inside another token
    final end = src.indexOf('endstream', start);
    if (end < 0) return;
    from = end + 9;

    final objAt = src.lastIndexOf('obj', kw);
    final dict = objAt < 0 ? '' : src.substring(objAt, kw);
    if (_nonContentRe.hasMatch(dict)) continue;

    var bodyEnd = end;
    final len = int.tryParse(_lengthRe.firstMatch(dict)?.group(1) ?? '');
    if (len != null && start + len <= end) {
      bodyEnd = start + len;
    } else {
      while (bodyEnd > start && (src.codeUnitAt(bodyEnd - 1) == 0x0A || src.codeUnitAt(bodyEnd - 1) == 0x0D)) {
        bodyEnd--;
      }
    }
    final decoded = _decodeStream(Uint8List.sublistView(bytes, start, bodyEnd), dict);
    if (decoded == null) continue;
    final text = latin1.decode(decoded);
    if (_textOpsRe.hasMatch(text)) yield text;
  }
}

/// Applies the stream's filters; null when a filter is unsupported or corrupt.
Uint8List? _decodeStream(Uint8List raw, String dict) {
  final filter = _filterRe.firstMatch(dict)?.group(1);
  if (filter == null) return raw;
  final names = [for (final m in _filterNameRe.allMatches(filter)) m.group(1)!];
  if (names.isEmpty) return raw;
  if (names.length != 1 || (names.single != 'FlateDecode' && names.single != 'Fl')) return null;
  try {
    return const ZLibDecoder().decodeBytes(raw, throwOnError: true, maxOutputSize: _maxInflatedBytes);
  } catch (_) {
    return null;
  }
}

/// Collapses runs of blanks inside lines and drops empty lines.
String _tidy(String text) => text
    .split('\n')
    .map((l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
    .where((l) => l.isNotEmpty)
    .join('\n');

/// A decoded PDF string operand (distinct from operator tokens).
class _PdfString {
  const _PdfString(this.text);
  final String text;
}

/// A content-stream operator such as `Tj` or `BT`.
class _Op {
  const _Op(this.name);
  final String name;
}

/// Placeholder for operands the extractor does not need (names, dictionaries).
const _ignored = Object();

/// Minimal content-stream interpreter that only tracks what affects text order.
class _ContentParser {
  _ContentParser(this.s);

  final String s;
  int _i = 0;
  final _out = StringBuffer();
  final _operands = <Object>[];

  /// Current baseline in text space, relative to the last `BT`.
  double _y = 0;
  double _leading = 0;
  double? _lastShownY;
  bool _pendingSpace = false;
  bool _forceNewline = false;

  String run() {
    while (true) {
      final token = _next();
      if (token == null) break;
      if (token is _Op) {
        _apply(token.name);
        _operands.clear();
      } else {
        _operands.add(token);
      }
    }
    return _out.toString();
  }

  void _apply(String op) {
    switch (op) {
      case 'BT':
        _y = 0;
      case 'ET':
        _pendingSpace = true;
      case 'Td' || 'TD':
        final ty = _num(_operands.length - 1);
        final tx = _num(_operands.length - 2);
        _y += ty;
        if (op == 'TD') _leading = -ty;
        if (tx != 0 || ty != 0) _pendingSpace = true;
      case 'Tm':
        _y = _num(_operands.length - 1);
        _pendingSpace = true;
      case 'TL':
        _leading = _num(_operands.length - 1);
      case 'T*':
        _y -= _leading;
        _forceNewline = true;
      case 'Tj':
        _showLast();
      case "'" || '"':
        _y -= _leading;
        _forceNewline = true;
        _showLast();
      case 'TJ':
        final arr = _operands.isEmpty ? null : _operands.last;
        if (arr is List<Object>) {
          final sb = StringBuffer();
          for (final e in arr) {
            if (e is _PdfString) {
              sb.write(e.text);
            } else if (e is num && e < -250 && sb.isNotEmpty) {
              sb.write(' '); // kerning gap wide enough to be a word space
            }
          }
          _show(sb.toString());
        }
      case 'ID':
        _skipInlineImage();
    }
  }

  double _num(int index) {
    if (index < 0 || index >= _operands.length) return 0;
    final v = _operands[index];
    return v is num ? v.toDouble() : 0;
  }

  void _showLast() {
    final last = _operands.isEmpty ? null : _operands.last;
    if (last is _PdfString) _show(last.text);
  }

  void _show(String raw) {
    final text = raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ');
    if (text.trim().isEmpty) return;
    final lastY = _lastShownY;
    if (lastY != null) {
      if (_forceNewline || (_y - lastY).abs() > 1) {
        _out.write('\n');
      } else if (_pendingSpace) {
        _out.write(' ');
      }
    }
    _forceNewline = false;
    _pendingSpace = false;
    _lastShownY = _y;
    _out.write(text);
  }

  // ---- tokenizer -------------------------------------------------------------

  static bool _isWhite(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0x00;

  static bool _isDelimiter(int c) =>
      c == 0x28 || c == 0x29 || c == 0x3C || c == 0x3E || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D || c == 0x2F || c == 0x25;

  static final _numberRe = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)$');

  /// Returns the next operand/operator, or null at end of stream.
  Object? _next() {
    while (_i < s.length) {
      final c = s.codeUnitAt(_i);
      if (_isWhite(c)) {
        _i++;
      } else if (c == 0x25) {
        // % comment to end of line
        while (_i < s.length && s.codeUnitAt(_i) != 0x0A && s.codeUnitAt(_i) != 0x0D) {
          _i++;
        }
      } else if (c == 0x28) {
        return _PdfString(_readLiteral());
      } else if (c == 0x3C) {
        if (_i + 1 < s.length && s.codeUnitAt(_i + 1) == 0x3C) {
          _skipDictionary();
          return _ignored;
        }
        return _PdfString(_readHex());
      } else if (c == 0x5B) {
        _i++;
        return _readArray();
      } else if (c == 0x2F) {
        _i++;
        _readRegular();
        return _ignored;
      } else if (c == 0x5D || c == 0x3E || c == 0x29 || c == 0x7B || c == 0x7D) {
        _i++; // stray delimiter
      } else {
        final word = _readRegular();
        if (_numberRe.hasMatch(word)) return double.parse(word);
        return _Op(word);
      }
    }
    return null;
  }

  String _readRegular() {
    final start = _i;
    while (_i < s.length) {
      final c = s.codeUnitAt(_i);
      if (_isWhite(c) || _isDelimiter(c)) break;
      _i++;
    }
    if (_i == start) _i++; // never stall on an unexpected byte
    return s.substring(start, _i);
  }

  List<Object> _readArray() {
    final items = <Object>[];
    while (_i < s.length) {
      final c = s.codeUnitAt(_i);
      if (c == 0x5D) {
        _i++;
        break;
      }
      if (_isWhite(c)) {
        _i++;
        continue;
      }
      if (c == 0x25) {
        // Comment: skip it here, or _next() would eat the closing ']' as a stray delimiter.
        while (_i < s.length && s.codeUnitAt(_i) != 0x0A && s.codeUnitAt(_i) != 0x0D) {
          _i++;
        }
        continue;
      }
      final token = _next();
      if (token == null) break;
      if (token is! _Op) items.add(token);
    }
    return items;
  }

  void _skipDictionary() {
    _i += 2;
    var depth = 1;
    while (_i < s.length && depth > 0) {
      final c = s.codeUnitAt(_i);
      if (c == 0x28) {
        _readLiteral();
      } else if (c == 0x3C && _i + 1 < s.length && s.codeUnitAt(_i + 1) == 0x3C) {
        depth++;
        _i += 2;
      } else if (c == 0x3E && _i + 1 < s.length && s.codeUnitAt(_i + 1) == 0x3E) {
        depth--;
        _i += 2;
      } else {
        _i++;
      }
    }
  }

  void _skipInlineImage() {
    final end = RegExp(r'\sEI(\s|$)').firstMatch(s.substring(_i));
    _i = end == null ? s.length : _i + end.end;
  }

  String _readLiteral() {
    _i++; // opening (
    var depth = 1;
    final units = <int>[];
    while (_i < s.length) {
      final c = s.codeUnitAt(_i++);
      if (c == 0x5C) {
        if (_i >= s.length) break;
        final e = s.codeUnitAt(_i++);
        if (e == 0x6E) {
          units.add(0x0A);
        } else if (e == 0x72) {
          units.add(0x0D);
        } else if (e == 0x74) {
          units.add(0x09);
        } else if (e == 0x62) {
          units.add(0x08);
        } else if (e == 0x66) {
          units.add(0x0C);
        } else if (e == 0x0D) {
          if (_i < s.length && s.codeUnitAt(_i) == 0x0A) _i++; // escaped CRLF: continuation
        } else if (e == 0x0A) {
          // escaped LF: line continuation, emits nothing
        } else if (e >= 0x30 && e <= 0x37) {
          var v = e - 0x30;
          for (var k = 0; k < 2 && _i < s.length; k++) {
            final d = s.codeUnitAt(_i);
            if (d < 0x30 || d > 0x37) break;
            v = v * 8 + (d - 0x30);
            _i++;
          }
          units.add(v & 0xFF);
        } else {
          units.add(e); // \( \) \\ and unknown escapes map to the char itself
        }
      } else if (c == 0x28) {
        depth++;
        units.add(c);
      } else if (c == 0x29) {
        if (--depth == 0) break;
        units.add(c);
      } else {
        units.add(c);
      }
    }
    return _decodeTextBytes(units);
  }

  String _readHex() {
    _i++; // opening <
    final digits = StringBuffer();
    while (_i < s.length) {
      final c = s.codeUnitAt(_i++);
      if (c == 0x3E) break;
      if (!_isWhite(c)) digits.writeCharCode(c);
    }
    var hex = digits.toString();
    if (hex.length.isOdd) hex = '${hex}0';
    final units = <int>[];
    for (var k = 0; k + 1 < hex.length; k += 2) {
      final v = int.tryParse(hex.substring(k, k + 2), radix: 16);
      if (v != null) units.add(v);
    }
    return _decodeTextBytes(units);
  }

  /// UTF-16BE when the bytes carry the FE FF BOM, otherwise one char per byte.
  static String _decodeTextBytes(List<int> b) {
    if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
      final units = <int>[for (var k = 2; k + 1 < b.length; k += 2) (b[k] << 8) | b[k + 1]];
      return String.fromCharCodes(units);
    }
    return String.fromCharCodes(b);
  }
}
