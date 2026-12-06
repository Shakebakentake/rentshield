import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rentshield/core/common/pdf_kit.dart';
import 'package:rentshield/core/common/pdf_text_extractor.dart';

String squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Minimal hand-written PDF: one object per content stream, no xref (the
/// extractor does not need one). [flate] compresses each stream.
Uint8List rawPdf(List<String> contents, {bool flate = false}) {
  final out = BytesBuilder()..add(latin1.encode('%PDF-1.4\n'));
  for (var i = 0; i < contents.length; i++) {
    final body = latin1.encode(contents[i]);
    final data = flate ? const ZLibEncoder().encodeBytes(body) : body;
    out
      ..add(latin1.encode('${i + 1} 0 obj\n<< /Length ${data.length}${flate ? ' /Filter /FlateDecode' : ''} >>\nstream\n'))
      ..add(data)
      ..add(latin1.encode('\nendstream\nendobj\n'));
  }
  out.add(latin1.encode('trailer\n<< >>\n%%EOF\n'));
  return out.toBytes();
}

void main() {
  group('package:pdf output (default compression)', () {
    test('extracts known sentences from a generated multi-page document', () async {
      const s1 = 'The Licensee shall pay a monthly licence fee of Rs. 45,000 (payable by the 5th).';
      const s2 = 'The security deposit shall be refunded on the day the keys are handed over.';
      const s3 = 'Second page: the Licensor shall not cut off water or electricity.';
      final doc = pw.Document();
      doc.addPage(pw.Page(build: (_) => pw.Column(children: [pw.Text(s1), pw.Text(s2)])));
      doc.addPage(pw.Page(build: (_) => pw.Text(s3)));
      final bytes = await doc.save();
      expect(latin1.decode(bytes), contains('/FlateDecode'), reason: 'exercise the inflate path');

      final text = extractPdfText(bytes);
      expect(squash(text), contains(s1));
      expect(squash(text), contains(s2));
      expect(squash(text), contains(s3));
      // Separate paragraphs land on separate lines; words of one line stay together.
      final lines = text.split('\n');
      expect(lines, contains(s1));
      expect(lines, contains(s2));
      expect(text.indexOf(s1), lessThan(text.indexOf(s3)));
    });

    test('wrapped paragraph keeps every word in order', () async {
      final para = List.generate(40, (i) => 'word$i').join(' ');
      final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Paragraph(text: para)));
      final text = extractPdfText(await doc.save());
      expect(squash(text), contains(para));
      expect(text.split('\n').length, greaterThan(1), reason: 'line wraps become newlines');
    });

    test('reads back a pdfSafe-d report built with pdf_kit', () async {
      final bytes = await buildReportPdf(
        title: 'Deposit Demand Notice',
        body: [pw.Text(pdfSafe('Refund of ₹1,35,000 is due — within 7 days.'))],
        generatedAt: DateTime.utc(2026, 11, 28),
      );
      final text = squash(extractPdfText(bytes));
      expect(text, contains('Deposit Demand Notice'));
      expect(text, contains('Refund of Rs.1,35,000 is due - within 7 days.'));
      expect(text, contains('RentShield'));
    });
  });

  group('content-stream operators and string encodings', () {
    test('literal escapes: \\( \\) \\\\ \\n \\t and octal', () {
      final bytes = rawPdf([r'BT /F1 12 Tf 72 720 Td (Rent \(monthly\) \\ \101\102C\tok) Tj ET']);
      expect(extractPdfText(bytes), r'Rent (monthly) \ ABC ok');
    });

    test('balanced unescaped parentheses inside a literal', () {
      final bytes = rawPdf(['BT 72 720 Td (clause (a) applies) Tj ET']);
      expect(extractPdfText(bytes), 'clause (a) applies');
    });

    test('hex strings: byte-per-char and UTF-16BE with BOM', () {
      final bytes = rawPdf(['BT 72 720 Td <48656C6C6F> Tj 0 -14 Td <FEFF00520075007000650065> Tj ET']);
      expect(extractPdfText(bytes), 'Hello\nRupee');
    });

    test('T*, quote operators and y moves create lines; x moves and ET create spaces', () {
      final bytes = rawPdf([
        'BT 14 TL 72 720 Td (Line one) Tj T* (Line two) Tj (more) \' ET\n'
            'BT 1 0 0 1 72 650 Tm (Left) Tj ET BT 1 0 0 1 200 650 Tm (Right) Tj ET\n'
            'BT 72 600 Td (Next) Tj 1 2 (Quoted) " ET',
      ]);
      expect(extractPdfText(bytes), 'Line one\nLine two\nmore\nLeft Right\nNext\nQuoted');
    });

    test('TJ arrays: small kerning joins, large gaps become spaces', () {
      final bytes = rawPdf(['BT 72 720 Td [(Sec) -20 (urity) -600 (deposit)] TJ ET']);
      expect(extractPdfText(bytes), 'Security deposit');
    });

    test('FlateDecode streams are inflated; multiple streams are joined in order', () {
      final bytes = rawPdf(['BT 72 720 Td (First page) Tj ET', 'BT 72 720 Td (Second page) Tj ET'], flate: true);
      expect(extractPdfText(bytes), 'First page\nSecond page');
    });

    test('dictionaries, names, comments and inline images are skipped', () {
      final bytes = rawPdf([
        '% comment (not text) Tj\n/P <</MCID 0>> BDC BT /F1 9 Tf 72 720 Td (Visible) Tj ET EMC\n'
            'BI /W 2 /H 1 /BPC 8 /CS /G ID \x00\xff EI\nBT 72 700 Td (After image) Tj ET',
      ]);
      expect(extractPdfText(bytes), 'Visible\nAfter image');
    });
  });

  group('returns empty string when nothing is extractable', () {
    test('empty and garbage input never throw', () {
      expect(extractPdfText(Uint8List(0)), '');
      expect(extractPdfText(Uint8List.fromList(List.generate(4096, (i) => (i * 37) % 256))), '');
      expect(extractPdfText(Uint8List.fromList(utf8.encode('not a pdf at all'))), '');
    });

    test('corrupt FlateDecode data is ignored', () {
      final good = rawPdf(['BT 72 720 Td (Readable) Tj ET']);
      final broken = latin1.encode('%PDF-1.4\n1 0 obj\n<< /Length 6 /Filter /FlateDecode >>\nstream\n'
          'xxxxxx\nendstream\nendobj\n');
      expect(extractPdfText(Uint8List.fromList([...broken, ...good])), 'Readable');
    });

    test('unsupported filters and image-only PDFs yield empty text', () {
      final dct = latin1.encode('%PDF-1.4\n1 0 obj\n<< /Subtype /Image /Length 4 /Filter /DCTDecode >>\nstream\n'
          '\xff\xd8\xff\xe0\nendstream\nendobj\n2 0 obj\n<< /Length 9 /Filter /ASCII85Decode >>\nstream\n'
          'BT (x) ET\nendstream\nendobj\n%%EOF');
      expect(extractPdfText(Uint8List.fromList(dct)), '');
    });

    test('streams without text operators are ignored', () {
      expect(extractPdfText(rawPdf(['0 0 m 100 100 l S'])), '');
    });

    test('hostile content never throws', () {
      for (final content in [
        'BT ${'[' * 100000} (x) TJ ET', // deep nesting
        'BT 72 720 Td (abc ${'(' * 1000} Tj ET', // unclosed literal
        "BT Td TD Tm TJ Tj ' \" T* TL ET", // operators without operands
        'BT <4G6> Tj <FEFF00> Tj ET', // bad hex
        'BT (pre) Tj ET BI /W 1 ID \x00\x01\x02', // inline image without EI
      ]) {
        expect(() => extractPdfText(rawPdf([content])), returnsNormally, reason: content);
      }
      expect(extractPdfText(Uint8List.fromList(latin1.encode('1 0 obj << /Length 999 >>\nstream\nBT (len) Tj ET\n'
          'endstream'))), 'len', reason: 'a /Length past endstream falls back to the endstream marker');
    });
  });

  test('a comment inside a TJ array does not swallow the closing bracket', () {
    expect(extractPdfText(rawPdf(['BT 72 720 Td [(Rent) %kern\n] TJ 0 -14 Td (Deposit) Tj ET'])), 'Rent\nDeposit');
  });
}
