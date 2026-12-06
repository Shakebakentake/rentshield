// Sign-stage engines that run before any money changes hands:
//  A) Ownership Cross-Checker - OCR text of owner ID, utility bill, draft agreement
//     and e-stamp compared for owner name, flat, tower, PIN and payee account.
//  B) WhatsApp Deal-Breaker Auditor - parses an exported/pasted chat, extracts the
//     verbal deal and flags scam/pressure patterns, then drafts a confirmation text.
//  C) Agreement Trap Scanner - JSON-driven clause scanner with state-aware checks.
// Pure Dart (no Flutter, no dart:io): compiles for web and VM.
import 'dart:convert';
import 'dart:math' as math;

import '../common/pdf_kit.dart' show inr;
import '../rules/state_rule_engine.dart';

// =============================================================================
// Shared
// =============================================================================

/// Traffic-light level used by every check in this file. Declared mildest first,
/// so a higher [Enum.index] means worse.
enum RiskLevel { green, amber, red }

/// The most severe level in [levels]; [RiskLevel.green] when empty.
RiskLevel worstLevel(Iterable<RiskLevel> levels) =>
    levels.fold(RiskLevel.green, (worst, l) => l.index > worst.index ? l : worst);

RiskLevel _levelByName(Object? name) =>
    RiskLevel.values.firstWhere((e) => e.name == name, orElse: () => RiskLevel.amber);

/// Placeholder used in drafted messages for any term that is still unknown.
const kPleaseConfirm = '[please confirm]';

/// Rupee display for WhatsApp/app text, Indian grouping, rounded to the rupee
/// (e.g. 135000 -> "₹1,35,000"). PDFs must use pdf_kit's `inr` instead.
String _rupees(double v) => '₹${inr(v, symbol: false)}';

/// Small number words seen in agreements and chats ("eleven (11) months").
const _numberWords = <String, double>{
  'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6,
  'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
  'fifteen': 15, 'eighteen': 18, 'twenty': 20, 'twenty-four': 24, 'thirty': 30,
  'forty-five': 45, 'sixty': 60, 'ninety': 90, 'half': 0.5,
};

/// First of [candidates] that parses as digits, else the first known number word.
double? _parseCount(List<String?> candidates) {
  for (final c in candidates) {
    final d = c == null ? null : double.tryParse(c);
    if (d != null) return d;
  }
  for (final c in candidates) {
    final w = c == null ? null : _numberWords[c.toLowerCase()];
    if (w != null) return w;
  }
  return null;
}

/// Converts a duration unit word (day/week/month/year, any plural) to days.
int _unitDays(String unit) {
  final u = unit.toLowerCase();
  if (u.startsWith('week')) return 7;
  if (u.startsWith('month')) return 30;
  if (u.startsWith('year')) return 365;
  return 1;
}

String _clip(String s, [int max = 200]) {
  final t = s.trim();
  return t.length <= max ? t : '${t.substring(0, max - 3).trimRight()}...';
}

double? _optDouble(Object? v) => (v as num?)?.toDouble();

// =============================================================================
// A) Ownership Cross-Checker
// =============================================================================

/// Which document an OCR text came from.
enum DocKind { ownerId, utilityBill, agreement, eStamp, other }

/// Outcome band of [nameSimilarity].
enum MatchLevel { match, partial, mismatch }

/// `match` at >= 0.85, `partial` at >= 0.6, otherwise `mismatch`.
MatchLevel matchLevelFor(double score) => score >= 0.85
    ? MatchLevel.match
    : score >= 0.6
        ? MatchLevel.partial
        : MatchLevel.mismatch;

const _honorifics = {
  'shri', 'shrimati', 'smt', 'sri', 'sh', 'mr', 'mrs', 'ms', 'miss', 'dr', 'late', 'kumari',
};

final _relationRe =
    RegExp(r'\b(?:[swdc]\s*/\s*o|son\s+of|wife\s+of|daughter\s+of|care\s+of)\b[\s\S]*$');

/// Canonical form of a person's name for comparison: lowercase, relation markers
/// (`S/o`, `W/o`, `D/o`, `C/o`, "son of" ...) and everything after them removed,
/// punctuation and digits stripped, honorifics (Shri, Smt, Sri, Mr, Mrs, Ms, Miss,
/// Dr, Late, Kumari, Sh) dropped, spaces collapsed.
/// `"Shri R.K. Sharma S/o Late Mohan Lal"` -> `"r k sharma"`.
String normalizeName(String raw) {
  final s = raw
      .toLowerCase()
      .replaceFirst(_relationRe, ' ')
      .replaceAll(RegExp(r'[^a-z\s]'), ' ');
  return s.split(RegExp(r'\s+')).where((t) => t.isNotEmpty && !_honorifics.contains(t)).join(' ');
}

/// Jaro-Winkler similarity of two strings in 0..1 (prefix scale 0.1, max prefix 4).
double jaroWinkler(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  final window = math.max(0, math.max(a.length, b.length) ~/ 2 - 1);
  final aHit = List.filled(a.length, false);
  final bHit = List.filled(b.length, false);
  var matches = 0;
  for (var i = 0; i < a.length; i++) {
    final hi = math.min(b.length - 1, i + window);
    for (var j = math.max(0, i - window); j <= hi; j++) {
      if (bHit[j] || a.codeUnitAt(i) != b.codeUnitAt(j)) continue;
      aHit[i] = bHit[j] = true;
      matches++;
      break;
    }
  }
  if (matches == 0) return 0;
  var transpositions = 0;
  var k = 0;
  for (var i = 0; i < a.length; i++) {
    if (!aHit[i]) continue;
    while (!bHit[k]) {
      k++;
    }
    if (a.codeUnitAt(i) != b.codeUnitAt(k)) transpositions++;
    k++;
  }
  final m = matches.toDouble();
  final jaro = (m / a.length + m / b.length + (m - transpositions / 2) / m) / 3;
  var prefix = 0;
  while (prefix < 4 && prefix < a.length && prefix < b.length && a[prefix] == b[prefix]) {
    prefix++;
  }
  return jaro + prefix * 0.1 * (1 - jaro);
}

/// Token score: exact 1, initial vs. word with the same first letter 0.9,
/// otherwise Jaro-Winkler when >= 0.85 (OCR typos), else 0.
double _tokenScore(String x, String y) {
  if (x == y) return 1;
  if (x.length == 1 || y.length == 1) return x[0] == y[0] ? 0.9 : 0;
  final jw = jaroWinkler(x, y);
  return jw >= 0.85 ? jw : 0;
}

/// Index of the surname: the last token longer than one letter (or the last token).
int _surnameIndex(List<String> t) {
  for (var i = t.length - 1; i >= 0; i--) {
    if (t[i].length > 1) return i;
  }
  return t.length - 1;
}

/// Order-insensitive similarity of two person names in 0..1.
///
/// Both names are [normalizeName]d and split into tokens; tokens are paired
/// greedily by best per-token score (exact, initial-to-word 0.9, or Jaro-Winkler
/// >= 0.85). Jaro-Winkler pairing is allowed only when the pair involves a
/// surname: given names must match exactly or by initial, because siblings often
/// share a surname and have rhyming given names ("Rajesh" / "Rakesh" Sharma).
/// Each pair is weighted 2 when it involves either name's surname, 1 otherwise.
/// Unpaired tokens left on both sides count as conflicts at full weight; surplus
/// tokens of the longer name count at a quarter weight (a dropped middle name),
/// except a dropped first given name, which counts in full. So "R. K. Sharma" vs
/// "Rajesh Kumar Sharma" ~0.95, "Rajesh Sharma" vs "Rajesh Kumar Sharma" ~0.92,
/// "Sharma" vs "Rajesh Sharma" ~0.67, a different surname <= 0.5.
/// Limitation: Latin-script names only; Devanagari OCR needs transliteration first.
double nameSimilarity(String a, String b) {
  final ta = normalizeName(a).split(' ').where((t) => t.isNotEmpty).toList();
  final tb = normalizeName(b).split(' ').where((t) => t.isNotEmpty).toList();
  if (ta.isEmpty || tb.isEmpty) return 0;
  final surA = _surnameIndex(ta);
  final surB = _surnameIndex(tb);
  double weight(List<String> t, int i, int sur) => i == sur ? 2 : (t[i].length == 1 ? 0.5 : 1);
  double pairWeight(int i, int j) => math.max(weight(ta, i, surA), weight(tb, j, surB));
  double pairScore(int i, int j) {
    final s = _tokenScore(ta[i], tb[j]);
    final fuzzy = s < 1 && ta[i].length > 1 && tb[j].length > 1;
    return fuzzy && i != surA && j != surB ? 0 : s;
  }

  final pairs = <(int, int, double)>[
    for (var i = 0; i < ta.length; i++)
      for (var j = 0; j < tb.length; j++)
        if (pairScore(i, j) > 0) (i, j, pairScore(i, j)),
  ]..sort((x, y) {
      final byScore = y.$3.compareTo(x.$3);
      return byScore != 0 ? byScore : pairWeight(y.$1, y.$2).compareTo(pairWeight(x.$1, x.$2));
    });
  final usedA = <int>{};
  final usedB = <int>{};
  var num = 0.0;
  var den = 0.0;
  for (final (i, j, s) in pairs) {
    if (usedA.contains(i) || usedB.contains(j)) continue;
    usedA.add(i);
    usedB.add(j);
    final w = pairWeight(i, j);
    num += s * w;
    den += w;
  }
  int byWeightA(int x, int y) => weight(ta, y, surA).compareTo(weight(ta, x, surA));
  int byWeightB(int x, int y) => weight(tb, y, surB).compareTo(weight(tb, x, surB));
  final leftA = [for (var i = 0; i < ta.length; i++) if (!usedA.contains(i)) i]..sort(byWeightA);
  final leftB = [for (var j = 0; j < tb.length; j++) if (!usedB.contains(j)) j]..sort(byWeightB);
  final conflicts = math.min(leftA.length, leftB.length);
  for (var k = 0; k < conflicts; k++) {
    den += pairWeight(leftA[k], leftB[k]);
  }
  double surplus(List<String> t, int i, int sur) =>
      weight(t, i, sur) * (i == 0 && i != sur && t[i].length > 1 ? 1 : 0.25);
  for (final i in leftA.skip(conflicts)) {
    den += surplus(ta, i, surA);
  }
  for (final j in leftB.skip(conflicts)) {
    den += surplus(tb, j, surB);
  }
  return den == 0 ? 0 : num / den;
}

const _labelAlternatives =
    r'name\s+of\s+(?:the\s+)?(?:consumer|customer|owner|licensor|lessor|landlord)|consumer\s+name|customer\s+name|owner\s*/\s*licensor|owner\s+name|owner|licensor|lessor|landlord|first\s+party(?:\s+name)?|name';
final _labelValueRe =
    RegExp('^\\s*($_labelAlternatives)\\b[^a-z0-9\\n]{0,12}?[:=\\-]\\s*(.+)\$', caseSensitive: false);
final _labelOnlyRe = RegExp('^\\s*($_labelAlternatives)\\b[^a-z0-9]*\$', caseSensitive: false);
final _valueStopRe = RegExp(
    r'\s{2,}|[|,;(\[\d]|\b(?:[swdc]\s*/\s*o|son\s+of|wife\s+of|daughter\s+of|care\s+of|aged?|address|r/o|residing|resident|consumer|account|a/c|bill|meter|mobile|phone|dob|date|hereinafter|having|pan|aadhaar)\b',
    caseSensitive: false);
const _nameStopWords = {
  'the', 'parties', 'party', 'agreement', 'licensor', 'licensee', 'lessor', 'lessee', 'landlord',
  'tenant', 'owner', 'and', 'of', 'said', 'hereinafter', 'consumer', 'bill', 'government', 'india',
  'department', 'tax', 'income', 'account', 'number', 'permanent', 'card', 'male', 'female',
  'address', 'date', 'birth', 'heirs', 'assigns', 'executors', 'administrators', 'successors',
  'representatives', 'legal', 'stamp', 'certificate', 'electricity', 'limited', 'ltd',
};
final _idHeaderRe = RegExp(
    r'\b(?:income|tax|department|govt|government|india|permanent|account|number|signature|card|unique|identification|authority|enrolment|male|female|dob|birth|father|husband|address|help|www|uidai|aadhaar|vid)\b',
    caseSensitive: false);
final _panRe = RegExp(r'\b[A-Z]{5}\d{4}[A-Z]\b');
final _dobLineRe =
    RegExp(r'\b(?:dob|d\.o\.b|date\s+of\s+birth|year\s+of\s+birth|yob)\b', caseSensitive: false);
const _partyNamePrefix = r"((?:(?:mr|mrs|ms|shri|smt|sri|sh|dr)\.?\s+)?[a-z][a-z.' ]{1,60}?)";
const _partyNameEnd =
    r"\s*(?=,|\(|\b(?:[swdc]\s*/\s*o|son\s+of|wife\s+of|daughter\s+of|aged?|r/o|residing|resident|having|hereinafter|an?\s+adult|an?\s+indian)\b)";
final _betweenRe =
    RegExp([r'\bbetween\s*:?\s+', _partyNamePrefix, _partyNameEnd].join(), caseSensitive: false);
final _andPartyRe = RegExp([r'\band\s*:?\s+', _partyNamePrefix, _partyNameEnd].join(), caseSensitive: false);
final _roleRe = RegExp(
    r'''\bhereinafter\s+(?:called|referred\s+to\s+as|known\s+as)\s+(?:the\s+)?["'(]*\s*(licensor|lessor|landlord|owner|first\s+party|licensee|lessee|tenant|second\s+party)''',
    caseSensitive: false);
final _tenantRoleRe = RegExp(r'licensee|lessee|tenant|second', caseSensitive: false);

/// Trims an OCR label value down to a plausible person name, or null.
String? _cleanNameValue(String raw) {
  var v = raw;
  final stop = _valueStopRe.firstMatch(v);
  if (stop != null) v = v.substring(0, stop.start);
  v = v.replaceAll(RegExp(r'^[\s.:\-]+|[\s:\-]+$'), '').replaceAll(RegExp(r'\s+'), ' ');
  if (!RegExp(r"^[A-Za-z][A-Za-z.' ]*$").hasMatch(v)) return null;
  final tokens = normalizeName(v).split(' ').where((t) => t.isNotEmpty).toList();
  if (tokens.isEmpty || tokens.length > 6) return null;
  if (tokens.any(_nameStopWords.contains) || !tokens.any((t) => t.length > 1)) return null;
  return v;
}

/// How much a label is trusted as the owner's name for a document kind.
double _labelScore(String label, DocKind kind) {
  final l = label.toLowerCase();
  final consumer = l.contains('consumer') || l.contains('customer');
  final party = !consumer && RegExp(r'owner|licensor|lessor|landlord|first').hasMatch(l);
  return switch (kind) {
    DocKind.utilityBill => consumer ? 3 : (party ? 2.5 : 2),
    DocKind.agreement || DocKind.eStamp => party ? 3 : 1,
    DocKind.ownerId => party ? 2 : (consumer ? 1.5 : 3),
    DocKind.other => party || consumer ? 2.5 : 2,
  };
}

/// Candidate owner names found in OCR [text], best first, de-duplicated by
/// [normalizeName].
///
/// Heuristics: "Label: value" lines (Name, Owner, Owner/Licensor, Consumer Name,
/// Name of Consumer, Licensor, Lessor, Landlord, First Party), a label alone on
/// its line followed by the value on the next line (new PAN layout), the PAN card
/// layout (first name-like line after the "Income Tax Department" header), the
/// Aadhaar layout (name line just above DOB / Year of Birth), and for agreements
/// and e-stamps the party named after "BETWEEN" whose role is the licensor (if
/// the licensee is listed first, the party after "AND" is used). Scores depend on
/// [kind]; e.g. "Consumer Name" outranks "Name" on a utility bill.
/// Limitation: label/layout heuristics, not layout-aware OCR; a misread label can
/// rank a wrong line first, which the cross-check reports as a mismatch to verify.
List<String> extractCandidateNames(String text, DocKind kind) {
  final found = <String, (String, double, int)>{};
  var order = 0;
  void add(String? raw, double score) {
    final display = raw == null ? null : _cleanNameValue(raw);
    if (display == null) return;
    final key = normalizeName(display);
    final prev = found[key];
    if (prev == null || prev.$2 < score) found[key] = (display, score, prev?.$3 ?? order++);
  }

  final lines = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();
  for (var i = 0; i < lines.length; i++) {
    final m = _labelValueRe.firstMatch(lines[i]);
    if (m != null) {
      add(m.group(2), _labelScore(m.group(1)!, kind));
      continue;
    }
    final only = _labelOnlyRe.firstMatch(lines[i]);
    if (only != null) {
      final next = lines.skip(i + 1).where((l) => l.isNotEmpty).firstOrNull;
      add(next, _labelScore(only.group(1)!, kind) - 0.1);
    }
  }

  final idScore = kind == DocKind.ownerId ? 2.8 : 1.0;
  if (_panRe.hasMatch(text) || RegExp(r'income\s+tax', caseSensitive: false).hasMatch(text)) {
    final nameLine = lines.where((l) => !_idHeaderRe.hasMatch(l) && _cleanNameValue(l) != null).firstOrNull;
    add(nameLine, idScore);
  }
  for (var i = 1; i < lines.length; i++) {
    if (!_dobLineRe.hasMatch(lines[i])) continue;
    final prev = lines.take(i).toList().reversed.where((l) => l.isNotEmpty).firstOrNull;
    if (prev != null && !_idHeaderRe.hasMatch(prev)) add(prev, idScore + 0.1);
  }

  if (kind != DocKind.ownerId && kind != DocKind.utilityBill) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ');
    for (final m in _betweenRe.allMatches(flat)) {
      final role = _roleRe.firstMatch(flat.substring(m.end, math.min(flat.length, m.end + 600)));
      if (role == null || !_tenantRoleRe.hasMatch(role.group(1)!)) {
        add(m.group(1), 2.5);
      } else {
        final rest = flat.substring(m.end + role.end, math.min(flat.length, m.end + role.end + 600));
        final landlord = _andPartyRe.allMatches(rest).map((a) => a.group(1)).where((n) => _cleanNameValue(n!) != null).firstOrNull;
        add(landlord, 2.5);
      }
    }
  }

  final ranked = found.values.toList()
    ..sort((a, b) {
      final byScore = b.$2.compareTo(a.$2);
      return byScore != 0 ? byScore : a.$3.compareTo(b.$3);
    });
  return [for (final r in ranked) r.$1];
}

/// Flat, tower/wing/block and PIN code found in a document.
class FlatIdentifiers {
  const FlatIdentifiers({this.flat, this.tower, this.pin});

  /// Normalized flat/unit id, uppercase alphanumerics only (e.g. "A1203").
  final String? flat;

  /// Normalized tower/wing/block id (e.g. "B" for "Tower B" or "B Wing").
  final String? tower;

  /// Six-digit PIN code without spaces.
  final String? pin;

  bool get isEmpty => flat == null && tower == null && pin == null;

  Map<String, dynamic> toJson() => {'flat': flat, 'tower': tower, 'pin': pin};

  factory FlatIdentifiers.fromJson(Map<String, dynamic> j) => FlatIdentifiers(
        flat: j['flat'] as String?,
        tower: j['tower'] as String?,
        pin: j['pin'] as String?,
      );
}

/// Uppercase alphanumeric flat id with label words removed: "Flat No. A-1203" -> "A1203".
String normalizeFlatId(String raw) => raw
    .toUpperCase()
    .replaceAll(RegExp(r'\b(?:FLAT|UNIT|APARTMENT|APT|DOOR|NO|NUMBER)\b'), '')
    .replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// Uppercase tower id with label words removed: "Tower B" / "B-Wing" -> "B".
String normalizeTowerId(String raw) => raw
    .toUpperCase()
    .replaceAll(RegExp(r'\b(?:TOWER|WING|BLOCK|BLDG|BUILDING|NO)\b'), '')
    .replaceAll(RegExp(r'[^A-Z0-9]'), '');

final _flatRe = RegExp(
    r'\b(?:flat|unit|apartment|apt|door)\b\.?\s*(?:no\b\.?|number\b|#)?\s*[:.\-]?\s*(?!rs\b|inr\b)((?:[a-z]{1,2}\s*[-/]?\s*)?\d{1,5}(?:\s*[-/]\s*\d{1,4})?[a-z]?)(?![a-z0-9%])',
    caseSensitive: false);
final _towerAfterRe = RegExp(
    r'\b(?:tower|wing|block|bldg|building)\b\.?\s*(?:no\b\.?)?\s*[:\-]?\s*([a-z]\d{0,2}|\d{1,3}[a-z]?)(?![a-z0-9])',
    caseSensitive: false);
final _lowerLetterRe = RegExp(r'^[a-z]$');
final _towerBeforeRe = RegExp(r'(?:^|[^\w-])([A-Z]|\d{1,2})\s*-?\s*(?:[Ww]ing|WING|[Tt]ower|TOWER|[Bb]lock|BLOCK)\b');
final _pinLabelRe = RegExp(r'\b(?:pin\s*(?:code)?|pincode|postal\s+code)\s*[:\-.]?\s*([1-9]\d{2}\s?\d{3})(?![\d,])',
    caseSensitive: false);
final _pinLooseRe =
    RegExp(r'(?:^|[a-z)]\s*[-,]?\s*)([1-9]\d{2}\s?\d{3})(?![\d,])', caseSensitive: false, multiLine: true);
final _notPinContextRe =
    RegExp(r'(?:rs|inr|no|number|amount|a/c|account|units?|kwh|consumed)\.?\s*[-:]?\s*$', caseSensitive: false);

/// Extracts flat/unit number ("Flat No. A-1203", "Flat 1203", "Unit 12-03",
/// "Apartment 304"), tower/wing/block ("Tower B", "Wing C", "Block 4", "B Wing")
/// and PIN code (labelled, or a 6-digit number after a place name such as
/// "Mumbai - 400076") from [text]. First occurrence wins for each.
FlatIdentifiers extractFlatIdentifiers(String text) {
  final flat = _flatRe.firstMatch(text)?.group(1);
  // A lowercase single letter is an article ("the building a lift"), not a tower id.
  final after = _towerAfterRe.allMatches(text).where((m) => !_lowerLetterRe.hasMatch(m.group(1)!)).firstOrNull;
  final before = _towerBeforeRe.firstMatch(text);
  final tower = (after == null || (before != null && before.start < after.start)) ? before : after;
  String? pin = _pinLabelRe.firstMatch(text)?.group(1);
  if (pin == null) {
    for (final m in _pinLooseRe.allMatches(text)) {
      final context = text.substring(math.max(0, m.start - 12), m.start + m.group(0)!.indexOf(m.group(1)!));
      if (_notPinContextRe.hasMatch(context)) continue;
      pin = m.group(1);
      break;
    }
  }
  return FlatIdentifiers(
    flat: flat == null ? null : normalizeFlatId(flat),
    tower: tower == null ? null : normalizeTowerId(tower.group(1)!),
    pin: pin?.replaceAll(' ', ''),
  );
}

/// Same flat when ids are equal, or the numeric part matches and only one side
/// carries a tower letter prefix ("1203" vs "A1203").
bool _sameFlat(String a, String b) {
  if (a == b) return true;
  final pa = RegExp(r'^([A-Z]*)(.*)$').firstMatch(a)!;
  final pb = RegExp(r'^([A-Z]*)(.*)$').firstMatch(b)!;
  return pa.group(2) == pb.group(2) && (pa.group(1)!.isEmpty || pb.group(1)!.isEmpty);
}

/// One line of the ownership cross-check report.
class CheckItem {
  const CheckItem({required this.id, required this.title, required this.level, required this.detail});

  /// Stable id of the check, e.g. `name_ownerId_vs_agreement`, `flat_consistency`,
  /// `tower_consistency`, `pin_consistency`, `payee_account`, `doc_missing_eStamp`.
  final String id;
  final String title;
  final RiskLevel level;
  final String detail;

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'level': level.name, 'detail': detail};

  factory CheckItem.fromJson(Map<String, dynamic> j) => CheckItem(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        level: _levelByName(j['level']),
        detail: j['detail'] as String? ?? '',
      );
}

/// Result of [OwnershipCrossCheck.run].
class CrossCheckReport {
  const CrossCheckReport({required this.items, required this.ownerNamesFound, this.ownerName});

  final List<CheckItem> items;

  /// Best owner-name candidate read from each provided document.
  final Map<DocKind, String> ownerNamesFound;

  /// Reference owner name used for the payee check (override, else ID, else agreement).
  final String? ownerName;

  /// Worst level across [items]; green when there are none.
  RiskLevel get overall => worstLevel(items.map((i) => i.level));

  Map<String, dynamic> toJson() => {
        'items': [for (final i in items) i.toJson()],
        'overall': overall.name,
        'ownerNamesFound': {for (final e in ownerNamesFound.entries) e.key.name: e.value},
        'ownerName': ownerName,
      };

  factory CrossCheckReport.fromJson(Map<String, dynamic> j) {
    final names = (j['ownerNamesFound'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CrossCheckReport(
      items: [for (final i in j['items'] as List? ?? const []) CheckItem.fromJson((i as Map).cast<String, dynamic>())],
      ownerNamesFound: {
        for (final e in names.entries)
          if (DocKind.values.any((k) => k.name == e.key)) DocKind.values.byName(e.key): e.value as String,
      },
      ownerName: j['ownerName'] as String?,
    );
  }
}

String _docLabel(DocKind k) => switch (k) {
      DocKind.ownerId => 'Owner ID',
      DocKind.utilityBill => 'Utility bill',
      DocKind.agreement => 'Draft agreement',
      DocKind.eStamp => 'E-stamp (first party)',
      DocKind.other => 'Other document',
    };

/// Pre-token scam check: are the owner, the flat and the payee the same across
/// the documents the tenant was shown?
abstract final class OwnershipCrossCheck {
  /// Cross-checks OCR texts of the owner's ID (PAN/Aadhaar), a utility bill, the
  /// draft agreement and, optionally, the e-stamp certificate.
  ///
  /// Missing or blank owner ID / bill / agreement -> amber "not provided"; the
  /// e-stamp is checked only when [eStampText] is non-null (blank -> amber).
  /// Owner names are compared pairwise across documents (a user-typed
  /// [ownerNameOverride] replaces the name read from the ID): match -> green,
  /// partial -> amber, mismatch -> red, except that a mismatch involving the
  /// utility bill is amber (bills are often still in a previous owner's or
  /// parent's name). Flat number must be present in bill and agreement and agree
  /// with each other and with [expectedFlat]; tower/wing must agree and be named in
  /// the agreement; PIN codes must agree. A [payeeAccountName] (bank account
  /// holder the tenant is asked to pay) that does not match the owner is red.
  static CrossCheckReport run({
    String? ownerIdText,
    String? utilityBillText,
    String? agreementText,
    String? eStampText,
    String? ownerNameOverride,
    String? expectedFlat,
    String? expectedTower,
    String? payeeAccountName,
  }) {
    final items = <CheckItem>[];
    final override = ownerNameOverride?.trim() ?? '';
    final texts = <DocKind, String>{
      DocKind.ownerId: ownerIdText?.trim() ?? '',
      DocKind.utilityBill: utilityBillText?.trim() ?? '',
      DocKind.agreement: agreementText?.trim() ?? '',
      if (eStampText != null) DocKind.eStamp: eStampText.trim(),
    };
    final names = <DocKind, String>{};
    for (final MapEntry(key: kind, value: text) in texts.entries) {
      if (text.isEmpty) {
        items.add(CheckItem(
          id: 'doc_missing_${kind.name}',
          title: '${_docLabel(kind)} not provided',
          level: RiskLevel.amber,
          detail: 'Upload or paste the ${_docLabel(kind).toLowerCase()} so it can be checked before you pay any token.',
        ));
        continue;
      }
      final name = extractCandidateNames(text, kind).firstOrNull;
      if (name != null) {
        names[kind] = name;
      } else if (!(kind == DocKind.ownerId && override.isNotEmpty)) {
        items.add(CheckItem(
          id: 'name_unreadable_${kind.name}',
          title: 'Owner name not found on ${_docLabel(kind).toLowerCase()}',
          level: RiskLevel.amber,
          detail: 'Could not read a name from this document. Check it manually or retake a clearer photo.',
        ));
      }
    }
    if (override.isNotEmpty) names[DocKind.ownerId] = override;

    final kinds = names.keys.toList()..sort((a, b) => a.index.compareTo(b.index));
    for (var i = 0; i < kinds.length; i++) {
      for (var j = i + 1; j < kinds.length; j++) {
        items.add(_namePair(kinds[i], names[kinds[i]]!, kinds[j], names[kinds[j]]!));
      }
    }

    final bill = texts[DocKind.utilityBill]!.isEmpty ? null : extractFlatIdentifiers(texts[DocKind.utilityBill]!);
    final agreement = texts[DocKind.agreement]!.isEmpty ? null : extractFlatIdentifiers(texts[DocKind.agreement]!);
    items.addAll(_flatChecks(bill, agreement, expectedFlat, expectedTower));

    final ownerName = names[DocKind.ownerId] ?? names[DocKind.agreement] ?? names[DocKind.eStamp] ?? names[DocKind.utilityBill];
    final payee = payeeAccountName?.trim() ?? '';
    if (payee.isNotEmpty) items.add(_payeeCheck(payee, ownerName));

    return CrossCheckReport(items: items, ownerNamesFound: names, ownerName: ownerName);
  }

  static CheckItem _namePair(DocKind a, String nameA, DocKind b, String nameB) {
    final score = nameSimilarity(nameA, nameB);
    final level = matchLevelFor(score);
    final involvesBill = a == DocKind.utilityBill || b == DocKind.utilityBill;
    final pct = (score * 100).round();
    return CheckItem(
      id: 'name_${a.name}_vs_${b.name}',
      title: 'Owner name: ${_docLabel(a)} vs ${_docLabel(b)}',
      level: switch (level) {
        MatchLevel.match => RiskLevel.green,
        MatchLevel.partial => RiskLevel.amber,
        MatchLevel.mismatch => involvesBill ? RiskLevel.amber : RiskLevel.red,
      },
      detail: switch (level) {
        MatchLevel.match => '"$nameA" matches "$nameB" ($pct%).',
        MatchLevel.partial => '"$nameA" only partly matches "$nameB" ($pct%). Could be a relative or a co-owner: '
            'ask for proof of ownership or a written authorisation from the owner.',
        MatchLevel.mismatch => involvesBill
            ? '"$nameA" does not match "$nameB" ($pct%). Bills are often not transferred after a sale or '
                'inheritance: ask for the sale deed / mutation record or a recent property-tax receipt.'
            : '"$nameA" does not match "$nameB" ($pct%). The person signing may not be the owner. '
                'Do not pay any token until the owner confirms in person with original ID.',
      },
    );
  }

  static List<CheckItem> _flatChecks(
      FlatIdentifiers? bill, FlatIdentifiers? agreement, String? expectedFlat, String? expectedTower) {
    final items = <CheckItem>[];
    final docs = <DocKind, FlatIdentifiers>{
      DocKind.utilityBill: ?bill,
      DocKind.agreement: ?agreement,
    };
    for (final MapEntry(key: kind, value: ids) in docs.entries) {
      if (ids.flat == null) {
        items.add(CheckItem(
          id: 'flat_missing_${kind.name}',
          title: 'Flat number not found on ${_docLabel(kind).toLowerCase()}',
          level: RiskLevel.amber,
          detail: kind == DocKind.agreement
              ? 'The agreement must state the exact flat number so it covers the flat you are renting.'
              : 'Could not read a flat number from the bill. Check that it is for this flat.',
        ));
      }
    }
    if (bill?.flat != null && agreement?.flat != null) {
      final same = _sameFlat(bill!.flat!, agreement!.flat!);
      items.add(CheckItem(
        id: 'flat_consistency',
        title: same ? 'Flat number matches on bill and agreement' : 'Flat number mismatch',
        level: same ? RiskLevel.green : RiskLevel.red,
        detail: same
            ? 'Both documents refer to flat ${agreement.flat}.'
            : 'Bill says flat ${bill.flat}, agreement says ${agreement.flat}. The bill may belong to another flat.',
      ));
    }
    final exp = (expectedFlat?.trim().isNotEmpty ?? false) ? normalizeFlatId(expectedFlat!) : null;
    if (exp != null && exp.isNotEmpty) {
      final found = {for (final e in docs.entries) if (e.value.flat != null) e.key: e.value.flat!};
      final wrong = [for (final e in found.entries) if (!_sameFlat(e.value, exp)) '${_docLabel(e.key)}: ${e.value}'];
      if (found.isNotEmpty) {
        items.add(CheckItem(
          id: 'flat_expected',
          title: wrong.isEmpty ? 'Documents are for the flat you saw' : 'Documents are for a different flat',
          level: wrong.isEmpty ? RiskLevel.green : RiskLevel.red,
          detail: wrong.isEmpty
              ? 'Flat $exp appears on the documents.'
              : 'You expected flat $exp, but ${wrong.join('; ')}.',
        ));
      }
    }

    final expTower = (expectedTower?.trim().isNotEmpty ?? false) ? normalizeTowerId(expectedTower!) : null;
    final towers = <String, String>{
      if (bill?.tower != null) _docLabel(DocKind.utilityBill): bill!.tower!,
      if (agreement?.tower != null) _docLabel(DocKind.agreement): agreement!.tower!,
      if (expTower != null && expTower.isNotEmpty) 'Expected': expTower,
    };
    if (towers.isNotEmpty) {
      if (agreement != null && agreement.tower == null) {
        items.add(const CheckItem(
          id: 'tower_missing_agreement',
          title: 'Tower / wing not named in the agreement',
          level: RiskLevel.amber,
          detail: 'Add the tower/wing/block to the property description so the unit is unambiguous.',
        ));
      }
      final distinct = towers.values.toSet();
      if (distinct.length > 1) {
        items.add(CheckItem(
          id: 'tower_consistency',
          title: 'Tower / wing mismatch',
          level: RiskLevel.red,
          detail: [for (final e in towers.entries) '${e.key}: ${e.value}'].join('; '),
        ));
      } else if (agreement?.tower != null) {
        items.add(CheckItem(
          id: 'tower_consistency',
          title: 'Tower / wing consistent',
          level: RiskLevel.green,
          detail: 'Tower/wing ${distinct.single} on every document that names one.',
        ));
      }
    }

    if (docs.isNotEmpty) {
      final bp = bill?.pin;
      final ap = agreement?.pin;
      if (bp != null && ap != null) {
        items.add(CheckItem(
          id: 'pin_consistency',
          title: bp == ap ? 'PIN code matches' : 'PIN code mismatch',
          level: bp == ap ? RiskLevel.green : RiskLevel.red,
          detail: bp == ap ? 'Both documents give PIN $bp.' : 'Bill PIN $bp vs agreement PIN $ap: different localities.',
        ));
      } else {
        final missing = [for (final e in docs.entries) if (e.value.pin == null) _docLabel(e.key).toLowerCase()];
        items.add(CheckItem(
          id: 'pin_consistency',
          title: 'PIN code could not be compared',
          level: RiskLevel.amber,
          detail: missing.isEmpty
              ? 'Provide both the bill and the agreement to compare PIN codes.'
              : 'PIN code not found on: ${missing.join(', ')}.',
        ));
      }
    }
    return items;
  }

  static CheckItem _payeeCheck(String payee, String? owner) {
    if (owner == null) {
      return CheckItem(
        id: 'payee_account',
        title: 'Payee could not be verified',
        level: RiskLevel.amber,
        detail: 'No owner name was found to compare with the account holder "$payee".',
      );
    }
    final level = matchLevelFor(nameSimilarity(payee, owner));
    return switch (level) {
      MatchLevel.match => CheckItem(
          id: 'payee_account',
          title: 'Payee is the owner',
          level: RiskLevel.green,
          detail: 'Account holder "$payee" matches owner "$owner".',
        ),
      MatchLevel.partial => CheckItem(
          id: 'payee_account',
          title: 'Payee only partly matches the owner',
          level: RiskLevel.amber,
          detail: 'Account holder "$payee" vs owner "$owner". Confirm it is the owner\'s own account before paying.',
        ),
      MatchLevel.mismatch => CheckItem(
          id: 'payee_account',
          title: "Third-party payee: insist on paying the owner's own account",
          level: RiskLevel.red,
          detail: 'Account holder "$payee" is not the owner "$owner". Pay the token and deposit only into an '
              'account in the owner\'s name, against a written receipt.',
        ),
    };
  }
}

// =============================================================================
// B) WhatsApp Deal-Breaker Auditor
// =============================================================================

/// Sender used when the chat is plain pasted text without export headers.
const kUnknownSender = 'Unknown';

/// One chat message. [at] is local time from the export header (null for pasted text).
class ChatMessage {
  const ChatMessage({this.at, required this.sender, required this.text});

  final DateTime? at;
  final String sender;
  final String text;

  Map<String, dynamic> toJson() => {'at': at?.toIso8601String(), 'sender': sender, 'text': text};

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        at: j['at'] == null ? null : DateTime.tryParse(j['at'] as String),
        sender: j['sender'] as String? ?? kUnknownSender,
        text: j['text'] as String? ?? '',
      );
}

const _chatDateTime =
    r'(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2,4}),?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?[\s\u202f\u00a0]*([ap]\.?\s?m\.?)?';
final _androidRe = RegExp(['^', _chatDateTime, r'\s+-\s+([^:]{1,60}?):\s?(.*)$'].join(), caseSensitive: false);
final _iosRe = RegExp([r'^\[', _chatDateTime, r'\]\s*([^:]{1,60}?):\s?(.*)$'].join(), caseSensitive: false);
final _androidSystemRe = RegExp(['^', _chatDateTime, r'\s+-\s+'].join(), caseSensitive: false);
final _iosSystemRe = RegExp([r'^\[', _chatDateTime, r'\]'].join(), caseSensitive: false);

/// Builds the header timestamp; day-first (Indian exports), swapped when the
/// "month" is > 12. Null when the values are not a real date/time.
DateTime? _chatTimestamp(RegExpMatch m) {
  var d = int.parse(m.group(1)!);
  var mo = int.parse(m.group(2)!);
  var y = int.parse(m.group(3)!);
  if (mo > 12 && d <= 12) (d, mo) = (mo, d);
  if (y < 100) y += 2000;
  var h = int.parse(m.group(4)!);
  final min = int.parse(m.group(5)!);
  final sec = int.tryParse(m.group(6) ?? '') ?? 0;
  final ampm = m.group(7)?.toLowerCase();
  if (ampm != null) {
    if (h < 1 || h > 12) return null;
    final pm = ampm.startsWith('p');
    if (pm && h < 12) h += 12;
    if (!pm && h == 12) h = 0;
  }
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || min > 59 || sec > 59) return null;
  final dt = DateTime(y, mo, d, h, min, sec);
  return dt.month == mo && dt.day == d ? dt : null;
}

/// Parses a WhatsApp chat export or pasted text.
///
/// Supports Android (`12/03/26, 10:15 pm - Name: msg`) and iOS
/// (`[12/03/26, 10:15:22 AM] Name: msg`) exports, 12h/24h clocks, narrow no-break
/// spaces before am/pm, and multi-line messages (lines without a header are
/// appended to the previous message). System lines such as the encryption notice
/// are skipped. Text with no export header at all becomes one message from
/// [kUnknownSender]. Blank input returns an empty list.
List<ChatMessage> parseChat(String raw) {
  final out = <ChatMessage>[];
  DateTime? at;
  String? sender;
  StringBuffer? body;
  var sawHeader = false;
  void flush() {
    final (who, buf) = (sender, body);
    if (who != null && buf != null) {
      final text = buf.toString().trim();
      if (text.isNotEmpty) out.add(ChatMessage(at: at, sender: who, text: text));
    }
    sender = null;
    body = null;
  }

  for (final rawLine in raw.split(RegExp(r'\r\n|\r|\n'))) {
    final line = rawLine.replaceAll(RegExp('[\u200e\u200f\ufeff]'), '');
    final m = _iosRe.firstMatch(line) ?? _androidRe.firstMatch(line);
    if (m != null) {
      flush();
      sawHeader = true;
      at = _chatTimestamp(m);
      sender = m.group(8)!.trim();
      body = StringBuffer(m.group(9)!);
    } else if (_iosSystemRe.hasMatch(line) || _androidSystemRe.hasMatch(line)) {
      flush();
      sawHeader = true;
    } else {
      body?.write('\n$line');
    }
  }
  flush();
  if (sawHeader) return out;
  final text = raw.trim();
  return text.isEmpty ? const [] : [ChatMessage(sender: kUnknownSender, text: text)];
}

/// The verbal deal reconstructed from a chat. All fields are optional: null
/// means "not mentioned". Amounts are rupees (double); later messages override
/// earlier ones (negotiations converge on the last figure).
class DealTerms {
  const DealTerms({
    this.rent,
    this.deposit,
    this.depositMonths,
    this.token,
    this.brokerage,
    this.brokerageMonths,
    this.brokerageTrigger,
    this.maintenance,
    this.maintenanceIncluded,
    this.possessionDate,
    this.lockInMonths,
    this.noticeMonths,
  });

  final double? rent;

  /// Rupee deposit; computed as months x rent when given as "2 months deposit".
  final double? deposit;

  /// Deposit stated in months of rent ("2 months deposit"), if so stated.
  final double? depositMonths;
  final double? token;
  final double? brokerage;

  /// Brokerage stated in months of rent ("one month rent as brokerage").
  final double? brokerageMonths;

  /// Raw phrase saying when brokerage is due, e.g. "after agreement signing".
  final String? brokerageTrigger;

  /// Monthly maintenance amount.
  final double? maintenance;

  /// true = included in rent, false = extra, null = not clear.
  final bool? maintenanceIncluded;

  /// Raw date phrase as written ("1st March", "15/04/2026", "next week").
  final String? possessionDate;
  final int? lockInMonths;

  /// Notice period in months; a notice given in days is rounded to the nearest
  /// month (minimum 1).
  final int? noticeMonths;

  DealTerms copyWith({
    double? rent,
    double? deposit,
    double? depositMonths,
    double? token,
    double? brokerage,
    double? brokerageMonths,
    String? brokerageTrigger,
    double? maintenance,
    bool? maintenanceIncluded,
    String? possessionDate,
    int? lockInMonths,
    int? noticeMonths,
  }) =>
      DealTerms(
        rent: rent ?? this.rent,
        deposit: deposit ?? this.deposit,
        depositMonths: depositMonths ?? this.depositMonths,
        token: token ?? this.token,
        brokerage: brokerage ?? this.brokerage,
        brokerageMonths: brokerageMonths ?? this.brokerageMonths,
        brokerageTrigger: brokerageTrigger ?? this.brokerageTrigger,
        maintenance: maintenance ?? this.maintenance,
        maintenanceIncluded: maintenanceIncluded ?? this.maintenanceIncluded,
        possessionDate: possessionDate ?? this.possessionDate,
        lockInMonths: lockInMonths ?? this.lockInMonths,
        noticeMonths: noticeMonths ?? this.noticeMonths,
      );

  Map<String, dynamic> toJson() => {
        'rent': rent,
        'deposit': deposit,
        'depositMonths': depositMonths,
        'token': token,
        'brokerage': brokerage,
        'brokerageMonths': brokerageMonths,
        'brokerageTrigger': brokerageTrigger,
        'maintenance': maintenance,
        'maintenanceIncluded': maintenanceIncluded,
        'possessionDate': possessionDate,
        'lockInMonths': lockInMonths,
        'noticeMonths': noticeMonths,
      };

  factory DealTerms.fromJson(Map<String, dynamic> j) => DealTerms(
        rent: _optDouble(j['rent']),
        deposit: _optDouble(j['deposit']),
        depositMonths: _optDouble(j['depositMonths']),
        token: _optDouble(j['token']),
        brokerage: _optDouble(j['brokerage']),
        brokerageMonths: _optDouble(j['brokerageMonths']),
        brokerageTrigger: j['brokerageTrigger'] as String?,
        maintenance: _optDouble(j['maintenance']),
        maintenanceIncluded: j['maintenanceIncluded'] as bool?,
        possessionDate: j['possessionDate'] as String?,
        lockInMonths: j['lockInMonths'] as int?,
        noticeMonths: j['noticeMonths'] as int?,
      );
}

final _amountRe = RegExp(
    r'(?:(rs\.?|inr|₹)\s*)?(\d{1,3}(?:,\d{2,3})+(?:\.\d+)?|\d+(?:\.\d+)?)\s*(k|thousand|lakhs?|lacs?|l|crores?|cr)?(?![a-z0-9])',
    caseSensitive: false);
final _amountNotMoneyAfterRe = RegExp(
    r'^\s*(?:%|percent|months?|mnths?|days?|years?|yrs?|hours?|hrs?|am|pm|sq|sqft|square|bhk|th|st|nd|rd|floor|people|persons)\b',
    caseSensitive: false);
final _amountNotMoneyBeforeRe = RegExp(
    r'(?:\b(?:flat|unit|apartment|apt|no\.?|number|tower|wing|floor|block|plot|sector|phase|house|room|door|pin|pincode|code)\s*[:.\-#]?\s*[a-z]?\s*[-/]?\s*|\d[/\-:.]|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?\s*(?:\d{1,2}(?:st|nd|rd|th)?,?\s*)?)$',
    caseSensitive: false);

/// Rupee value of an [_amountRe] match, rounded to the paisa so "2.3L" is exactly
/// 230000 (binary floating point would give 229999.99999999997 and break cap checks).
double? _amountValue(RegExpMatch m) {
  final base = double.tryParse(m.group(2)!.replaceAll(',', ''));
  if (base == null) return null;
  final unit = m.group(3)?.toLowerCase();
  final multiplier = switch (unit) {
    null => 1,
    'k' || 'thousand' => 1000,
    final u when u.startsWith('c') => 10000000,
    _ => 100000,
  };
  return (base * multiplier * 100).round() / 100;
}

/// Parses one rupee amount written the Indian way: "45k", "45,000", "Rs 45000",
/// "Rs. 1,20,000", "₹45,000", "1.2L", "1.2 lakh", "2 lakhs", "INR 2.5 lac",
/// "1 crore". Rounded to the paisa. Returns null when [text] contains no amount.
double? parseInrAmount(String text) {
  final m = _amountRe.firstMatch(text.trim());
  return m == null ? null : _amountValue(m);
}

/// Money amounts in [text] with their spans, skipping numbers that are clearly
/// not money (dates, times, flat numbers, durations, phone numbers, bare years).
List<(int, int, double)> _moneyIn(String text) {
  final out = <(int, int, double)>[];
  for (final m in _amountRe.allMatches(text)) {
    final value = _amountValue(m);
    if (value == null) continue;
    final marked = m.group(1) != null || m.group(3) != null;
    final grouped = m.group(2)!.contains(',');
    if (!marked) {
      if (!grouped && value < 500) continue;
      if (m.group(2)!.length >= 9) continue; // phone / account numbers
      if (_amountNotMoneyAfterRe.hasMatch(text.substring(m.end))) continue;
      if (_amountNotMoneyBeforeRe.hasMatch(text.substring(math.max(0, m.start - 24), m.start))) continue;
    }
    out.add((m.start, m.end, value));
  }
  return out;
}

enum _Term { rent, deposit, token, brokerage, maintenance }

final _termKeywords = <_Term, RegExp>{
  _Term.rent: RegExp(r'\brent(?:al)?\b|\bper\s+month\b|\bp\.?\s?m\b|/\s*(?:month|mo)\b|\bmonthly\b'),
  _Term.deposit: RegExp(r'\b(?:security\s+)?deposit\b|\bsecurity\b'),
  _Term.token: RegExp(r'\btoken\b|\bbooking\s+(?:amount|money|advance)\b|\badvance\b|\bbayana\b'),
  _Term.brokerage: RegExp(r'\bbrokerage\b|\bcommission\b|\bbroker\b'),
  _Term.maintenance: RegExp(r'\bmaintenance\b|\bmaint\b|\bsociety\s+charges?\b'),
};
final _monthsMultiplierBeforeRe = RegExp(r"months?'?s?\s*(?:of\s+)?(?:the\s+)?$");

/// Assigns each money amount in one lowercase message to the nearest unused
/// keyword: preceding keyword preferred ("rent is 45k"), else following ("45k rent").
Map<_Term, double> _termAmounts(String t) {
  final kws = <(int, int, _Term)>[
    for (final e in _termKeywords.entries)
      for (final m in e.value.allMatches(t))
        if (!(e.key == _Term.rent &&
            _monthsMultiplierBeforeRe.hasMatch(t.substring(math.max(0, m.start - 14), m.start))))
          (m.start, m.end, e.key),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final amounts = _moneyIn(t);
  final used = <int>{};
  final out = <_Term, double>{};
  bool amountBetween(int from, int to) => amounts.any((a) => a.$1 >= from && a.$2 <= to);
  for (final a in amounts) {
    int? pre;
    int? post;
    for (var k = 0; k < kws.length; k++) {
      if (used.contains(k)) continue;
      final kw = kws[k];
      if (kw.$2 <= a.$1 && a.$1 - kw.$2 <= 40 && !amountBetween(kw.$2, a.$1)) pre = k;
      if (kw.$1 >= a.$2 && kw.$1 - a.$2 <= 25 && !amountBetween(a.$2, kw.$1) && post == null) post = k;
    }
    final dPre = pre == null ? null : a.$1 - kws[pre].$2;
    final dPost = post == null ? null : kws[post].$1 - a.$2;
    final pick = (pre != null && (post == null || dPre! <= dPost! + 10)) ? pre : post;
    if (pick == null) continue;
    used.add(pick);
    out[kws[pick].$3] = a.$3;
  }
  return out;
}

const _countWord = r'\b(\d+(?:\.\d+)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|half)';
final _depositMonthsRes = [
  RegExp([_countWord, r"\s*(?:months?'?s?|mnths?)\s*(?:of\s+)?(?:rent\s+)?(?:as\s+)?(?:security\s+)?(?:deposit|security)\b"].join()),
  RegExp([r'\b(?:security\s+)?deposit\b[^.\n\d]{0,20}?', _countWord, r'\s*(?:months?|mnths?)\b'].join()),
  RegExp([_countWord, r"\s*(?:months?'?s?)\s+advance\b"].join()),
];
final _brokerageMonthsRes = [
  RegExp([_countWord, r"\s*(?:months?'?s?)\s*(?:of\s+)?(?:rent\s+)?(?:as\s+)?(?:brokerage|commission)\b"].join()),
  RegExp([r'\b(?:brokerage|commission)\b[^.\n\d]{0,20}?', _countWord, r"\s*months?'?s?\b"].join()),
];
final _brokerageDaysRe = RegExp(r"(\d+)\s*days?'?\s*(?:of\s+)?rent\s*(?:as\s+)?(?:brokerage|commission)\b|\b(?:brokerage|commission)\b[^.\n\d]{0,20}?(\d+)\s*days?'?\s*(?:of\s+)?rent\b");
final _lockInRes = [
  RegExp([r'lock[\s-]?in(?:\s+period)?(?:\s+(?:of|is|will\s+be|:))?\s*(?:of\s+)?', _countWord, r'\s*(?:months?|mnths?)\b'].join()),
  RegExp([_countWord, r'\s*(?:months?|mnths?)\s*(?:of\s+)?lock[\s-]?in\b'].join()),
];
final _noticeRes = [
  RegExp([_countWord, r"\s*(months?|days?)'?s?\s*(?:prior\s+|advance\s+|written\s+)?notice\b"].join()),
  RegExp([r'\bnotice(?:\s+period)?(?:\s+(?:of|is|will\s+be|:))?\s*', _countWord, r'\s*(months?|days?)\b'].join()),
];
final _maintExcludedRe = RegExp(
    r'\b(?:maintenance|maint)\b[^.\n]{0,25}?\b(?:extra|separate(?:ly)?|excluded|exclusive|additional|not\s+included|on\s+top|over\s+and\s+above)\b|\b(?:plus|excluding|exclusive\s+of|without)\s+maintenance\b|\+\s*(?:(?:rs\.?|inr|₹)\s*)?(?:[\d.,]+\s*(?:k|thousand)?\s*)?maintenance\b');
final _maintIncludedRe = RegExp(
    r'\b(?:maintenance|maint)\b[^.\n]{0,25}?\b(?:included|inclusive|incl)\b|\b(?:including|inclusive\s+of|incl\.?\s+of|with)\s+maintenance\b|\ball[\s-]?inclusive\b');
final _brokerageTriggerRe = RegExp(
    r'\b(?:on|upon|at\s+the\s+time\s+of|after|before)\s+(?:the\s+)?(?:agreement\s+)?(?:signing|signature|registration|possession|move[\s-]?in|handover|key\s+handover|agreement(?:\s+signing)?)\b');
const _monthNames =
    r'(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
final _dateExpr = [
  r'(?:\d{1,2}(?:st|nd|rd|th)?\s*(?:of\s+)?',
  _monthNames,
  r'\.?(?:,?\s*\d{4})?|',
  _monthNames,
  r'\.?\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s*\d{4})?|\d{1,2}[/.\-]\d{1,2}(?:[/.\-]\d{2,4})?|(?:this|next|coming)\s+(?:week|month|weekend|monday|tuesday|wednesday|thursday|friday|saturday|sunday)|tomorrow|immediately|today)',
].join();
final _possessionRes = [
  RegExp([
    r'\b(?:possession|move[\s-]?in|moving\s+in|shift(?:ing)?|handover|hand\s+over|keys|available|occupy|occupation|start(?:ing)?\s+date)\b[^.\n?]{0,30}?\b(?:from|on|by|after|before|in)?\s*(',
    _dateExpr,
    r')(?![a-z0-9])',
  ].join(), caseSensitive: false),
  RegExp(['(', _dateExpr, r')\s*(?:onwards\s+)?(?:possession|move[\s-]?in|shifting)\b'].join(), caseSensitive: false),
];

/// Reconstructs the verbal deal from [messages] (see [DealTerms]).
///
/// Amounts are bound to the nearest rent/deposit/token/brokerage/maintenance
/// keyword in the same message; "N months deposit" and "one month rent
/// brokerage" are multiplied by the rent when it is known.
/// Limitation: keyword-proximity heuristic, not a language model; a counter-offer
/// without a keyword ("can you do 42k?") is not picked up.
DealTerms extractDealTerms(List<ChatMessage> messages) {
  double? rent, deposit, depositMonths, token, brokerage, brokerageMonths, maintenance;
  bool? maintIncluded;
  String? trigger, possession;
  int? lockIn, notice;
  for (final msg in messages) {
    final t = msg.text.toLowerCase();
    final amounts = _termAmounts(t);
    rent = amounts[_Term.rent] ?? rent;
    if (amounts[_Term.deposit] != null) {
      deposit = amounts[_Term.deposit];
      depositMonths = null;
    }
    token = amounts[_Term.token] ?? token;
    if (amounts[_Term.brokerage] != null) {
      brokerage = amounts[_Term.brokerage];
      brokerageMonths = null;
    }
    maintenance = amounts[_Term.maintenance] ?? maintenance;

    for (final re in _depositMonthsRes) {
      final m = re.firstMatch(t);
      final months = m == null ? null : _parseCount([m.group(1)]);
      if (months != null && amounts[_Term.deposit] == null) {
        depositMonths = months;
        deposit = null;
        break;
      }
    }
    for (final re in _brokerageMonthsRes) {
      final m = re.firstMatch(t);
      final months = m == null ? null : _parseCount([m.group(1)]);
      if (months != null && amounts[_Term.brokerage] == null) {
        brokerageMonths = months;
        brokerage = null;
        break;
      }
    }
    final days = _brokerageDaysRe.firstMatch(t);
    if (days != null && amounts[_Term.brokerage] == null) {
      brokerageMonths = double.parse(days.group(1) ?? days.group(2)!) / 30;
      brokerage = null;
    }
    if (_maintExcludedRe.hasMatch(t)) {
      maintIncluded = false;
    } else if (_maintIncludedRe.hasMatch(t)) {
      maintIncluded = true;
    }
    if (_termKeywords[_Term.brokerage]!.hasMatch(t)) {
      trigger = _brokerageTriggerRe.firstMatch(t)?.group(0) ?? trigger;
    }
    for (final re in _possessionRes) {
      final m = re.firstMatch(msg.text);
      if (m != null) {
        possession = m.group(1)!.replaceAll(RegExp(r'[\s.,]+$'), '');
        break;
      }
    }
    for (final re in _lockInRes) {
      final v = _parseCount([re.firstMatch(t)?.group(1)]);
      if (v != null) {
        lockIn = v.round();
        break;
      }
    }
    for (final re in _noticeRes) {
      final m = re.firstMatch(t);
      final v = m == null ? null : _parseCount([m.group(1)]);
      if (v != null) {
        notice = m!.group(2)!.startsWith('day') ? math.max(1, (v / 30).round()) : v.round();
        break;
      }
    }
  }
  if (rent != null) {
    if (deposit == null && depositMonths != null) deposit = depositMonths * rent;
    if (brokerage == null && brokerageMonths != null) brokerage = brokerageMonths * rent;
  }
  return DealTerms(
    rent: rent,
    deposit: deposit,
    depositMonths: depositMonths,
    token: token,
    brokerage: brokerage,
    brokerageMonths: brokerageMonths,
    brokerageTrigger: trigger,
    maintenance: maintenance,
    maintenanceIncluded: maintIncluded,
    possessionDate: possession,
    lockInMonths: lockIn,
    noticeMonths: notice,
  );
}

/// Ids of [DealBreakerFlag]s produced by [audit].
abstract final class DealFlagIds {
  static const tokenNoRefundTerms = 'token_no_refund_terms';
  static const tokenNonRefundable = 'token_non_refundable';
  static const possessionDateMissing = 'possession_date_missing';

  /// One flag per distinct verbal promise; [DealBreakerFlag.evidence] holds it.
  static const verbalPromise = 'verbal_promise';
  static const brokerageTriggerAmbiguous = 'brokerage_trigger_ambiguous';
  static const cashOrThirdParty = 'cash_or_third_party_payment';
  static const pressureTactic = 'pressure_tactic';
  static const maintenanceUnclear = 'maintenance_unclear';
  static const depositRefundTimingMissing = 'deposit_refund_timing_missing';
}

/// A risky pattern found in the chat. [severity] is red or amber; [evidence] is
/// the sentence that triggered it (empty when the flag is about something missing).
class DealBreakerFlag {
  const DealBreakerFlag({
    required this.id,
    required this.severity,
    required this.title,
    required this.explanation,
    required this.evidence,
  });

  /// One of [DealFlagIds].
  final String id;
  final RiskLevel severity;
  final String title;
  final String explanation;
  final String evidence;

  Map<String, dynamic> toJson() =>
      {'id': id, 'severity': severity.name, 'title': title, 'explanation': explanation, 'evidence': evidence};

  factory DealBreakerFlag.fromJson(Map<String, dynamic> j) => DealBreakerFlag(
        id: j['id'] as String? ?? '',
        severity: _levelByName(j['severity']),
        title: j['title'] as String? ?? '',
        explanation: j['explanation'] as String? ?? '',
        evidence: j['evidence'] as String? ?? '',
      );
}

final _tokenRe = RegExp(r'\btoken\b|\bbooking\s+(?:amount|money)\b|\bbayana\b|\badvance\b(?!\s+rent)');
final _monthsAdvanceRe = RegExp(r'\bmonths?\s+advance\b');

/// Token/advance/booking amount mentioned in [lower]; "N months advance" is a
/// deposit (Bengaluru usage), not a token.
bool _mentionsToken(String lower) => _tokenRe.hasMatch(lower.replaceAll(_monthsAdvanceRe, ' '));
final _nonRefundableRe = RegExp(
    r"\bnon[\s-]?refundable\b|\bnot\s+(?:be\s+)?refundable\b|\bno\s+refunds?\b|\b(?:won'?t|wont|will\s+not|cannot|can'?t)\s+(?:be\s+)?(?:refund(?:ed)?|return(?:ed)?|give\s+(?:it\s+)?back)\b");
final _refundTermsRe =
    RegExp(r'\brefundable\b|\brefund(?:ed)?\b|\breturn(?:ed)?\b|\bgive\s+(?:it\s+)?back\b|\bmoney\s+back\b');

/// Refund wording strong enough to count in a sentence that does not name the
/// token ("It is fully refundable"); a bare "I'll return your call" is not.
final _refundWordRe = RegExp(r'\brefund(?:able|ed)?\b|\breturned\b|\bgive\s+(?:it\s+)?back\b|\bmoney\s+back\b');
final _nonRefundWordRe = RegExp(r'\bnon[\s-]?refundable\b|\bnot\s+(?:be\s+)?refundable\b|\bno\s+refunds?\b');

/// Money other than the token; a refund sentence naming one of these is about it.
final _otherMoneyRe = RegExp(r'\b(?:deposit|security|brokerage|commission|maintenance)\b');
final _promiseRes = [
  RegExp(
      r"\b(?:will|i'?ll|we'?ll|he'?ll|she'?ll|they'?ll|shall|gonna|going\s+to)\s+(?:(?:get|have)\s+(?:[\w']+\s+){1,3}?)?(?:fix(?:ed)?|paint(?:ed)?|repaint(?:ed)?|repair(?:ed)?|install(?:ed)?|clean(?:ed)?|replace(?:d)?|service(?:d)?|change(?:d)?|provide|arrange|deep[\s-]clean(?:ed)?|redo|polish(?:ed)?|sort(?:ed)?)\b"),
  RegExp(r'\bwill\s+be\s+(?:done|fixed|painted|repaired|installed|cleaned|replaced|serviced|sorted|taken\s+care\s+of)\b'),
  // "don't worry" only together with a repair/readiness word ("don't worry, it will be ready").
  RegExp(
      r"\bdon'?t\s+worry\b[^.!?\n]{0,50}\b(?:done|fix|paint|repair|install|clean|sort|ready|take\s+care|handle|arrange|replace|service)|\b(?:done|fix(?:ed)?|paint(?:ed)?|repair(?:ed)?|install(?:ed)?|clean(?:ed)?|sorted|ready|replaced|serviced)\b[^.!?\n]{0,30}\bdon'?t\s+worry\b"),
];
final _cashScrubRe = RegExp(r"\b(?:no|not|never|don'?t|won'?t|without)\s+(?:\w+\s+){0,2}(?:in\s+)?cash\b");
final _cashRes = [
  RegExp(r'\b(?:cash\s+only|only\s+(?:in\s+)?cash|in\s+cash|by\s+cash|cash\s+payment|cash\s+please|hard\s+cash)\b'),
  RegExp(r'\bpay\s+(?:the\s+)?(?:\w+\s+)?cash\b'),
  RegExp(
      r"\b(?:pay|transfer|send|deposit|gpay|phonepe|paytm|upi)\b[^.\n]{0,40}\b(?:my|his|her|our)\s+(?:brother|sister|wife|husband|son|daughter|father|mother|cousin|friend|relative|manager|agent|caretaker|assistant|uncle|nephew|partner|colleague)(?:'?s)?\b"),
  RegExp(
      r"\b(?:brother|sister|wife|husband|son|daughter|father|mother|cousin|friend|relative|manager|agent|caretaker|uncle|nephew)'?s\s+(?:account|a/c|upi|number|gpay|phonepe|paytm)\b"),
  RegExp(r'\b(?:different|another|other)\s+(?:bank\s+)?(?:account|a/c|upi(?:\s+id)?)\b'),
  RegExp(r"\b(?:pay|transfer|send)\b[^.\n]{0,20}\b(?:the\s+)?(?:broker|agent)(?:'s)?\s+(?:account|upi|number)\b"),
];
final _pressureRes = [
  RegExp(r'\bpay\s+(?:it\s+|the\s+token\s+|token\s+|now\s+)?(?:today|now|immediately|right\s+now|tonight)\b'),
  RegExp(r'\btoday\s+itself\b|\bonly\s+today\b|\bvalid\s+(?:only\s+)?(?:for\s+)?today\b'),
  RegExp(
      r'\b(?:many|lots?\s+of|several|other|few|so\s+many|\d+)\s+(?:other\s+)?(?:people|parties|families|tenants|clients|persons)\s+(?:are\s+)?(?:interested|asking|waiting|ready|lined\s+up|coming)\b'),
  RegExp(r'\burgent(?:ly)?\b'),
  RegExp(r'\botherwise\b[^.\n]{0,40}\b(?:give|rent|let|hand)\b[^.\n]{0,20}\b(?:someone|somebody|another|other|others)\b'),
  RegExp(r'\b(?:someone|somebody)\s+else\b[^.\n]{0,30}\b(?:ready|interested|will\s+take|pay)'),
  RegExp(r'\bfirst\s+come,?\s+first\s+served?\b|\bbefore\s+(?:someone|somebody)\s+else\b|\bdecide\s+(?:fast|quickly|now|today)\b|\blast\s+chance\b'),
];
/// "No brokerage" / "brokerage free" / "zero commission": nothing to trigger.
final _noBrokerageRe = RegExp(
    r'\b(?:no|zero|nil|without|free\s+of)\s+(?:brokerage|commission|broker(?:age)?\s+fees?|broker)\b|\b(?:brokerage|commission|broker)[\s-]free\b');
final _depositRefundTimingRe = RegExp(
    r'\b(?:refund|return|back)[a-z]*\b[^.\n]{0,60}\b(?:within\s+\d+\s*(?:working\s+)?(?:days?|weeks?)|same\s+day|immediately|on\s+(?:the\s+)?(?:day|date)\b|(?:on|upon|at\s+the\s+time\s+of|while|when)\s+(?:you\s+)?(?:vacat|leav|moving\s+out|move\s+out|handover|hand\s+over|key))');
final _sentenceEndRe = RegExp(r'([.!?])\s+');

/// Splits a message into trimmed, non-empty sentences (and lines).
/// No regex lookbehind: older Safari (web build) cannot compile it.
List<String> _sentences(String text) => text
    .replaceAllMapped(_sentenceEndRe, (m) => '${m[1]}\n')
    .split('\n')
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

/// Flags deal-breakers in a parsed chat, most severe first (see [DealFlagIds]):
/// token/advance without refund terms (red), "non-refundable" token (red),
/// cash-only or pay-someone-else requests (red), missing possession date,
/// verbal repair/paint/clean promises (one flag each), brokerage without a
/// trigger ("on signing / after possession / after agreement"), pressure tactics,
/// unclear maintenance inclusion, and deposit mentioned without a refund timeline
/// (all amber). An empty chat yields no flags.
List<DealBreakerFlag> audit(List<ChatMessage> messages) {
  if (messages.isEmpty) return const [];
  final terms = extractDealTerms(messages);
  final flags = <DealBreakerFlag>[];
  final sentences = [for (final m in messages) ..._sentences(m.text)];
  String? firstSentence(RegExp re) => sentences.where((s) => re.hasMatch(s.toLowerCase())).firstOrNull;

  if (messages.any((m) => _mentionsToken(m.text.toLowerCase()))) {
    // Refund wording counts for the token when its sentence names the token, or
    // names no other money (a follow-up "It is non refundable"). A question
    // ("Is the token refundable?") states no terms.
    bool tokenSentence(String l) => _mentionsToken(l);
    bool neutral(String l) => !_otherMoneyRe.hasMatch(l);
    final nonRefundable = sentences.where((s) {
      final l = s.toLowerCase();
      return tokenSentence(l) ? _nonRefundableRe.hasMatch(l) : neutral(l) && _nonRefundWordRe.hasMatch(l);
    }).firstOrNull;
    final hasNonRefundable = nonRefundable != null;
    final hasRefundTerms = sentences.any((s) {
      final l = s.toLowerCase();
      if (l.trimRight().endsWith('?')) return false;
      final scrubbed = l.replaceAll(_nonRefundableRe, ' ');
      return tokenSentence(l) ? _refundTermsRe.hasMatch(scrubbed) : neutral(l) && _refundWordRe.hasMatch(scrubbed);
    });
    if (hasNonRefundable) {
      flags.add(DealBreakerFlag(
        id: DealFlagIds.tokenNonRefundable,
        severity: RiskLevel.red,
        title: 'Token is "non-refundable"',
        explanation: 'If the owner backs out, changes the terms or the documents do not check out, you lose the '
            'token. Pay a token only if it is fully refundable when the agreement is not signed.',
        evidence: _clip(nonRefundable),
      ));
    } else if (!hasRefundTerms) {
      flags.add(DealBreakerFlag(
        id: DealFlagIds.tokenNoRefundTerms,
        severity: RiskLevel.red,
        title: 'Token asked without refund terms',
        explanation: 'Nothing in the chat says the token comes back if the deal falls through. Get "fully '
            'refundable if the agreement is not executed" in writing before paying.',
        evidence: _clip(sentences.where((s) => _mentionsToken(s.toLowerCase())).firstOrNull ?? ''),
      ));
    }
  }

  final cashSentence = sentences
      .where((s) => _cashRes.any((re) => re.hasMatch(s.toLowerCase().replaceAll(_cashScrubRe, ' '))))
      .firstOrNull;
  if (cashSentence != null) {
    flags.add(DealBreakerFlag(
      id: DealFlagIds.cashOrThirdParty,
      severity: RiskLevel.red,
      title: "Cash or someone else's account",
      explanation: "Cash leaves no proof, and money sent to a relative's, broker's or other account is the most "
          "common rental scam. Pay only by bank transfer/UPI to the owner's own account, against a receipt.",
      evidence: _clip(cashSentence),
    ));
  }

  if (terms.possessionDate == null) {
    flags.add(const DealBreakerFlag(
      id: DealFlagIds.possessionDateMissing,
      severity: RiskLevel.amber,
      title: 'No possession / move-in date',
      explanation: 'Without a fixed date the flat can be "not ready" for weeks while your token is stuck. '
          'Lock the possession date in writing.',
      evidence: '',
    ));
  }

  final promises = <String>{
    for (final s in sentences)
      if (_promiseRes.any((re) => re.hasMatch(s.toLowerCase()))) _clip(s),
  };
  for (final p in promises) {
    flags.add(DealBreakerFlag(
      id: DealFlagIds.verbalPromise,
      severity: RiskLevel.amber,
      title: 'Verbal promise',
      explanation: 'Promises made in chat are easily forgotten after you pay. Get each one confirmed as a '
          'commitment to be completed before you move in, or written into the agreement.',
      evidence: p,
    ));
  }

  final brokerageRe = _termKeywords[_Term.brokerage]!;
  final brokerageSentence =
      sentences.where((s) => brokerageRe.hasMatch(s.toLowerCase()) && !_noBrokerageRe.hasMatch(s.toLowerCase())).firstOrNull;
  if (brokerageSentence != null && terms.brokerageTrigger == null) {
    flags.add(DealBreakerFlag(
      id: DealFlagIds.brokerageTriggerAmbiguous,
      severity: RiskLevel.amber,
      title: 'Brokerage due date not clear',
      explanation: 'It is not said when brokerage becomes payable. Agree that it is paid only after the agreement '
          'is signed and you get possession, never with the token.',
      evidence: _clip(brokerageSentence),
    ));
  }

  final pressure = sentences.where((s) => _pressureRes.any((re) => re.hasMatch(s.toLowerCase()))).firstOrNull;
  if (pressure != null) {
    flags.add(DealBreakerFlag(
      id: DealFlagIds.pressureTactic,
      severity: RiskLevel.amber,
      title: 'Pressure to pay quickly',
      explanation: '"Pay today, many people are interested" is a classic tactic to stop you checking documents. '
          'A genuine owner will wait a day for verification.',
      evidence: _clip(pressure),
    ));
  }

  if (terms.maintenanceIncluded == null) {
    final maint = firstSentence(_termKeywords[_Term.maintenance]!);
    flags.add(DealBreakerFlag(
      id: DealFlagIds.maintenanceUnclear,
      severity: RiskLevel.amber,
      title: 'Maintenance: included or extra?',
      explanation: terms.maintenance != null
          ? 'Maintenance of ${_rupees(terms.maintenance!)} is mentioned but not whether it is on top of the rent.'
          : 'The chat does not say whether society maintenance is included in the rent or charged extra.',
      evidence: _clip(maint ?? ''),
    ));
  }

  final depositRe = _termKeywords[_Term.deposit]!;
  final depositMentioned = terms.deposit != null || terms.depositMonths != null || firstSentence(depositRe) != null;
  final refundTimed =
      sentences.any((s) => depositRe.hasMatch(s.toLowerCase()) && _depositRefundTimingRe.hasMatch(s.toLowerCase()));
  if (depositMentioned && !refundTimed) {
    flags.add(DealBreakerFlag(
      id: DealFlagIds.depositRefundTimingMissing,
      severity: RiskLevel.amber,
      title: 'Deposit refund timing not agreed',
      explanation: 'Agree when the deposit comes back (ideally the day you hand over the keys) before you pay it.',
      evidence: _clip(firstSentence(depositRe) ?? ''),
    ));
  }

  return _bySeverity(flags, (f) => f.severity);
}

/// Stable red -> amber -> green ordering (List.sort is not guaranteed stable).
List<T> _bySeverity<T>(List<T> items, RiskLevel Function(T) level) => [
      for (final l in RiskLevel.values.reversed) ...items.where((i) => level(i) == l),
    ];

/// Drafts a polite, numbered WhatsApp message that locks every term in writing:
/// rent, maintenance (included/extra), deposit and its refund, token (fully
/// refundable within [tokenRefundDays] days if the agreement is not executed),
/// possession date, lock-in, notice, brokerage amount and trigger, payment to the
/// owner's own account, and each verbal promise from [flags] restated as a
/// pre-move-in commitment. Unknown values read [kPleaseConfirm]. Ends by asking
/// the other side to reply "Confirmed". Uses the Rupee sign (WhatsApp, not PDF).
String buildConfirmationMessage(
  DealTerms terms,
  List<DealBreakerFlag> flags, {
  String? tenantName,
  String? counterpartyName,
  String? flatLabel,
  int tokenRefundDays = 7,
}) {
  String money(double? v) => v == null ? kPleaseConfirm : _rupees(v);
  String months(double m) => m == m.roundToDouble() ? m.toInt().toString() : m.toString();
  final rent = terms.rent;

  final maintenance = switch (terms.maintenanceIncluded) {
    true => terms.maintenance == null
        ? 'included in the rent'
        : '${_rupees(terms.maintenance!)} per month, included in the rent',
    false => '${money(terms.maintenance)} per month, payable separately (not included in the rent)',
    null => terms.maintenance == null
        ? '$kPleaseConfirm (included in the rent or extra?)'
        : '${_rupees(terms.maintenance!)} per month, $kPleaseConfirm whether included in the rent or extra',
  };
  final depositAmount = terms.deposit != null
      ? _rupees(terms.deposit!)
      : terms.depositMonths != null
          ? "${months(terms.depositMonths!)} months' rent ($kPleaseConfirm amount)"
          : kPleaseConfirm;
  final brokerageAmount = terms.brokerage != null
      ? _rupees(terms.brokerage!)
      : terms.brokerageMonths != null
          ? "${months(terms.brokerageMonths!)} month's rent ($kPleaseConfirm amount)"
          : kPleaseConfirm;
  final possession = terms.possessionDate ?? kPleaseConfirm;

  final points = <String>[
    'Monthly rent: ${money(rent)}',
    'Maintenance: $maintenance',
    'Security deposit: $depositAmount, fully refundable on the day I hand back the keys, '
        'less only agreed deductions supported by bills',
    'Token amount: ${money(terms.token)}, fully refundable within $tokenRefundDays days if the agreement '
        'is not executed for any reason, and adjusted against the deposit on signing',
    'Possession / move-in date: $possession',
    'Lock-in period: ${terms.lockInMonths == null ? kPleaseConfirm : '${terms.lockInMonths} months, same for both of us'}',
    'Notice period: ${terms.noticeMonths == null ? kPleaseConfirm : '${terms.noticeMonths} month(s), same for both of us'}',
    'Brokerage: $brokerageAmount, payable ${terms.brokerageTrigger ?? kPleaseConfirm}',
    "All payments by bank transfer/UPI to the owner's own bank account, with a receipt",
    for (final f in flags)
      if (f.id == DealFlagIds.verbalPromise && f.evidence.isNotEmpty)
        'Before move-in (by ${terms.possessionDate ?? 'the possession date'}): "${f.evidence}"',
  ];

  final sb = StringBuffer()
    ..writeln('Hi ${counterpartyName?.trim().isNotEmpty ?? false ? counterpartyName!.trim() : 'there'},')
    ..writeln()
    ..writeln('Thank you for showing me ${flatLabel?.trim().isNotEmpty ?? false ? flatLabel!.trim() : 'the flat'}. '
        'Just so we are both clear, here is what we have agreed:')
    ..writeln();
  for (var i = 0; i < points.length; i++) {
    sb.writeln('${i + 1}. ${points[i]}');
  }
  sb
    ..writeln()
    ..writeln('Please reply "Confirmed" if this is correct, or let me know what to change. Thank you!');
  if (tenantName?.trim().isNotEmpty ?? false) sb.write(tenantName!.trim());
  return sb.toString().trimRight();
}

// =============================================================================
// C) Agreement Trap Scanner
// =============================================================================

/// How a trap is evaluated (see the `_schema` key of agreement_traps.json).
enum TrapMode { present, absent, computed }

/// One catalogue entry from assets/data/agreement_traps.json.
class AgreementTrap {
  const AgreementTrap({
    required this.id,
    required this.title,
    required this.category,
    required this.severity,
    required this.mode,
    required this.patterns,
    this.requireAll = const [],
    this.unless = const [],
    this.computed,
    this.states = const ['*'],
    required this.explanation,
    required this.amendment,
    this.greenTitle,
    this.stateNote,
  });

  final String id;
  final String title;
  final String category;

  /// [RiskLevel.red] or [RiskLevel.amber].
  final RiskLevel severity;
  final TrapMode mode;

  /// Compiled case-insensitive against normalized text.
  final List<RegExp> patterns;
  final List<RegExp> requireAll;
  final List<RegExp> unless;

  /// Name of the Dart check for [TrapMode.computed].
  final String? computed;

  /// `['*']` or state codes the trap applies to.
  final List<String> states;
  final String explanation;
  final String amendment;
  final String? greenTitle;

  /// State fact key appended to findings: essentialServices | entryNotice |
  /// depositRefund | disputeForum.
  final String? stateNote;

  bool appliesTo(String stateCode) => states.contains('*') || states.contains(stateCode);

  static const _stateNoteKeys = {'essentialServices', 'entryNotice', 'depositRefund', 'disputeForum'};

  /// Throws [FormatException] on an invalid regex, unknown mode/severity,
  /// unknown computed name or unknown stateNote key.
  factory AgreementTrap.fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String;
    List<RegExp> regexes(String key) => [
          for (final p in (j[key] as List? ?? const []))
            RegExp(p as String, caseSensitive: false),
        ];
    final mode = TrapMode.values.firstWhere((m) => m.name == j['mode'],
        orElse: () => throw FormatException('Trap $id: unknown mode ${j['mode']}'));
    final severity = RiskLevel.values.firstWhere((s) => s.name == j['severity'] && s != RiskLevel.green,
        orElse: () => throw FormatException('Trap $id: severity must be red or amber'));
    final computed = j['computed'] as String?;
    if (mode == TrapMode.computed && !_computedChecks.containsKey(computed)) {
      throw FormatException('Trap $id: unknown computed check $computed');
    }
    final stateNote = j['stateNote'] as String?;
    if (stateNote != null && !_stateNoteKeys.contains(stateNote)) {
      throw FormatException('Trap $id: unknown stateNote $stateNote');
    }
    return AgreementTrap(
      id: id,
      title: j['title'] as String,
      category: j['category'] as String? ?? 'legal',
      severity: severity,
      mode: mode,
      patterns: regexes('patterns'),
      requireAll: regexes('requireAll'),
      unless: regexes('unless'),
      computed: computed,
      states: [for (final s in (j['states'] as List? ?? const ['*'])) s as String],
      explanation: j['explanation'] as String? ?? '',
      amendment: j['amendment'] as String? ?? '',
      greenTitle: j['greenTitle'] as String?,
      stateNote: stateNote,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'severity': severity.name,
        'mode': mode.name,
        'patterns': [for (final r in patterns) r.pattern],
        'requireAll': [for (final r in requireAll) r.pattern],
        'unless': [for (final r in unless) r.pattern],
        'computed': computed,
        'states': states,
        'explanation': explanation,
        'amendment': amendment,
        'greenTitle': greenTitle,
        'stateNote': stateNote,
      };
}

/// Terms read from the agreement text. Null = not found.
class AgreementTerms {
  const AgreementTerms({
    this.rent,
    this.deposit,
    this.tenantNoticeDays,
    this.landlordNoticeDays,
    this.lockInMonths,
    this.escalationPct,
    this.leaseMonths,
    this.depositRefundDays,
    this.rentRevisionNoticeDays,
  });

  /// Monthly rent / licence fee in rupees.
  final double? rent;

  /// Security deposit in rupees (months x rent when stated in months).
  final double? deposit;

  /// Notice the tenant must give (months counted as 30 days).
  final int? tenantNoticeDays;

  /// Notice the landlord must give (months counted as 30 days).
  final int? landlordNoticeDays;
  final int? lockInMonths;

  /// Rent escalation percentage per revision.
  final double? escalationPct;

  /// Licence/lease period in months.
  final int? leaseMonths;

  /// Days after vacating within which the deposit is refunded (0 = on handover).
  final int? depositRefundDays;

  /// Written notice (days) promised before a rent revision.
  final int? rentRevisionNoticeDays;

  Map<String, dynamic> toJson() => {
        'rent': rent,
        'deposit': deposit,
        'tenantNoticeDays': tenantNoticeDays,
        'landlordNoticeDays': landlordNoticeDays,
        'lockInMonths': lockInMonths,
        'escalationPct': escalationPct,
        'leaseMonths': leaseMonths,
        'depositRefundDays': depositRefundDays,
        'rentRevisionNoticeDays': rentRevisionNoticeDays,
      };

  factory AgreementTerms.fromJson(Map<String, dynamic> j) => AgreementTerms(
        rent: _optDouble(j['rent']),
        deposit: _optDouble(j['deposit']),
        tenantNoticeDays: j['tenantNoticeDays'] as int?,
        landlordNoticeDays: j['landlordNoticeDays'] as int?,
        lockInMonths: j['lockInMonths'] as int?,
        escalationPct: _optDouble(j['escalationPct']),
        leaseMonths: j['leaseMonths'] as int?,
        depositRefundDays: j['depositRefundDays'] as int?,
        rentRevisionNoticeDays: j['rentRevisionNoticeDays'] as int?,
      );
}

/// One scanner result. Green findings are protective clauses found (or a
/// computed check passing) and carry an empty [amendment].
class TrapFinding {
  const TrapFinding({
    required this.trapId,
    required this.title,
    required this.severity,
    required this.category,
    required this.explanation,
    required this.amendment,
    required this.snippet,
    this.stateNote,
  });

  final String trapId;
  final String title;
  final RiskLevel severity;
  final String category;
  final String explanation;

  /// Copy-paste replacement clause ('' for green findings).
  final String amendment;

  /// Agreement text around the match (+/-80 chars) or the clause sentence;
  /// '' when the finding is about a missing clause.
  final String snippet;

  /// State-law fact backing the finding (e.g. "Section 55, MRCA 1999: ...").
  final String? stateNote;

  Map<String, dynamic> toJson() => {
        'trapId': trapId,
        'title': title,
        'severity': severity.name,
        'category': category,
        'explanation': explanation,
        'amendment': amendment,
        'snippet': snippet,
        'stateNote': stateNote,
      };

  factory TrapFinding.fromJson(Map<String, dynamic> j) => TrapFinding(
        trapId: j['trapId'] as String? ?? '',
        title: j['title'] as String? ?? '',
        severity: _levelByName(j['severity']),
        category: j['category'] as String? ?? '',
        explanation: j['explanation'] as String? ?? '',
        amendment: j['amendment'] as String? ?? '',
        snippet: j['snippet'] as String? ?? '',
        stateNote: j['stateNote'] as String?,
      );
}

/// Result of [AgreementTrapScanner.scan]; findings are red, then amber, then green.
class ScanReport {
  const ScanReport({
    required this.findings,
    required this.terms,
    required this.stateCode,
    required this.scannedAt,
    this.trapsVersion = '',
  });

  final List<TrapFinding> findings;

  /// Terms extracted from the agreement text.
  final AgreementTerms terms;
  final String stateCode;
  final DateTime scannedAt;
  final String trapsVersion;

  int get redCount => findings.where((f) => f.severity == RiskLevel.red).length;
  int get amberCount => findings.where((f) => f.severity == RiskLevel.amber).length;
  int get greenCount => findings.where((f) => f.severity == RiskLevel.green).length;

  /// 0..100: `clamp(100 - 15*red - 6*amber, 0, 100)`, then +2 per green, capped at 100.
  int get score => math.min(100, (100 - 15 * redCount - 6 * amberCount).clamp(0, 100) + 2 * greenCount);

  Map<String, dynamic> toJson() => {
        'findings': [for (final f in findings) f.toJson()],
        'terms': terms.toJson(),
        'stateCode': stateCode,
        'scannedAt': scannedAt.toIso8601String(),
        'trapsVersion': trapsVersion,
        'redCount': redCount,
        'amberCount': amberCount,
        'greenCount': greenCount,
        'score': score,
      };

  factory ScanReport.fromJson(Map<String, dynamic> j) => ScanReport(
        findings: [
          for (final f in j['findings'] as List? ?? const []) TrapFinding.fromJson((f as Map).cast<String, dynamic>()),
        ],
        terms: AgreementTerms.fromJson((j['terms'] as Map?)?.cast<String, dynamic>() ?? const {}),
        stateCode: j['stateCode'] as String? ?? 'GENERIC',
        scannedAt: DateTime.parse(j['scannedAt'] as String),
        trapsVersion: j['trapsVersion'] as String? ?? '',
      );
}

/// Normalizes agreement text for trap matching: Rupee sign, "Rs.", and "INR" /
/// "Rupees" before a figure -> "Rs", dots dropped from common abbreviations
/// (Mr., No., Smt. ...), "p.a." -> "per annum", curly quotes/dashes straightened,
/// all whitespace collapsed to single spaces. Case is preserved (patterns are
/// case-insensitive) so snippets read naturally.
String normalizeAgreementText(String raw) => raw
    .replaceAll('₹', ' Rs ')
    .replaceAll(RegExp(r'\b(?:INR|Rupees)\.?\s*(?=\d)', caseSensitive: false), 'Rs ')
    .replaceAll(RegExp('[‘’`´]'), "'")
    .replaceAll(RegExp('[“”]'), '"')
    .replaceAll(RegExp('[–—‐‑]'), '-')
    .replaceAllMapped(
        RegExp(r'\b(Rs|INR|No|Nos|Mr|Mrs|Ms|Dr|Smt|Shri|Sri|Sh|Viz|Etc|Vs|Pvt|Ltd|Sq|Ft)\.', caseSensitive: false),
        (m) => m.group(1)!)
    .replaceAll(RegExp(r'\bp\.\s?a\.', caseSensitive: false), 'per annum')
    .replaceAll(RegExp(r'\bi\.\s?e\.', caseSensitive: false), 'ie')
    .replaceAll(RegExp(r'\be\.\s?g\.', caseSensitive: false), 'eg')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

final _clauseEndRe = RegExp(r'([.;])\s+');

/// Clauses of normalized (single-line) agreement text, split after '.' or ';',
/// each with its start offset in [norm].
List<(int, String)> _clauseSpans(String norm) {
  final out = <(int, String)>[];
  var start = 0;
  void add(int end) {
    if (norm.substring(start, end).trim().isNotEmpty) out.add((start, norm.substring(start, end)));
  }

  for (final m in _clauseEndRe.allMatches(norm)) {
    add(m.start + 1);
    start = m.end;
  }
  add(norm.length);
  return out;
}

/// Clause texts of [norm] (see [_clauseSpans]).
List<String> _clauses(String norm) => [for (final (_, c) in _clauseSpans(norm)) c];
const _numToken = r'(\d+(?:\.\d+)?|[a-z]+(?:-[a-z]+)?)';
const _parenToken = r"\s*(?:\(\s*([a-z0-9]+)\s*\)\s*)?";
final _durationRe = RegExp([_numToken, _parenToken, r'(days?|weeks?|months?|years?)\b'].join(), caseSensitive: false);
final _noticeDurationRe = RegExp(
    [
      _numToken,
      _parenToken,
      r"(days?|weeks?|months?)(?:'s|s'|')?\s+(?:(?:prior|advance|written|clear|calendar)\s+)*notice\b|\bnotice\s+(?:period\s+)?(?:of\s+)?(?:at\s+least\s+|not\s+less\s+than\s+)?",
      _numToken,
      _parenToken,
      r'(days?|weeks?|months?)\b',
    ].join(),
    caseSensitive: false);
final _tenantWordRe = RegExp(r'\b(?:licensee|tenant|lessee|second\s+party)s?\b', caseSensitive: false);
final _landlordWordRe = RegExp(r'\b(?:licensor|landlord|lessor|owner|first\s+party)s?\b', caseSensitive: false);
final _bothWordRe = RegExp(
    r'\b(?:either\s+party|both\s+(?:the\s+)?parties|either\s+of\s+the\s+parties|each\s+party|either\s+side)\b',
    caseSensitive: false);
final _mutualRe = RegExp(
    r'\b(?:both\s+(?:the\s+)?parties|either\s+party|neither\s+party|neither\s+the\s+(?:licensor|landlord|lessor|owner)\s+nor|mutual(?:ly)?|(?:licensor|landlord|lessor|owner)\s+(?:as\s+well\s+as|and)\s+(?:the\s+)?(?:licensee|tenant|lessee)|(?:licensee|tenant|lessee)\s+(?:as\s+well\s+as|and)\s+(?:the\s+)?(?:licensor|landlord|lessor|owner))\b',
    caseSensitive: false);
final _lockInWordRe = RegExp(r'\block[\s-]?in\b', caseSensitive: false);
/// A lock-in clause that binds the landlord on its own ("The Licensor shall not
/// terminate during the lock-in period").
final _landlordBoundRe = RegExp(
    r'\b(?:licensor|landlord|lessor|owner)s?\b[^.;]{0,40}\b(?:(?:shall|will|can|may)\s+not|cannot|not\s+(?:be\s+)?entitled\s+to)\b[^.;]{0,30}\b(?:terminat|evict|revok|cancel|determin|ask|requir|call\s+upon)',
    caseSensitive: false);
final _revisionWordRe = RegExp(r'\b(?:revis|increas|enhanc|escalat|hike)', caseSensitive: false);
final _rentWordRe = RegExp(r'\b(?:rent|licen[cs]e\s+fee|compensation)\b', caseSensitive: false);
/// "rent ... Rs 40,000" (the window may not cross a deposit or stamp-paper mention).
final _rentAmountRe = RegExp(
    r'\b(?:rent|licen[cs]e\s+fee|compensation)\b(?:(?!\b(?:deposit|stamp)\b)[^.;]){0,80}?\bRs\s*(\d[\d,]*(?:\.\d+)?)',
    caseSensitive: false);
final _depositAmountRe = RegExp(r'\bdeposit\b[^.;]{0,100}?\bRs\s*(\d[\d,]*(?:\.\d+)?)', caseSensitive: false);
const _asDepositTail =
    r'[^.;]{0,80}?\b(?:as|towards|by\s+way\s+of)\s+(?:an?\s+|the\s+)?(?:(?:interest[\s-]free|refundable)\s+)*(?:security\s+)?deposit\b';
// "Rs 80,000 ... as interest free security deposit" / "Rs 40,000 per month as licence fee".
final _amountAsDepositRe = RegExp(['\\bRs\\s*(\\d[\\d,]*(?:\\.\\d+)?)', _asDepositTail].join(), caseSensitive: false);
final _asDepositAfterRe = RegExp(_asDepositTail, caseSensitive: false);
final _amountAsRentRe = RegExp(
    r'\bRs\s*(\d[\d,]*(?:\.\d+)?)[^.;]{0,60}?\b(?:as|towards|by\s+way\s+of)\s+(?:the\s+)?(?:monthly\s+)?(?:rent|licen[cs]e\s+fee|compensation)\b',
    caseSensitive: false);
final _depositMonthsAgreementRe = RegExp(
    [r'\bdeposit\b[^.;]{0,60}?', _numToken, _parenToken, r"months?'?s?\s+(?:of\s+(?:the\s+)?)?(?:monthly\s+)?(?:rent|licen[cs]e\s+fee)"].join(),
    caseSensitive: false);
final _leasePeriodRe =
    RegExp([r'\b(?:period|term|tenure|duration)\s+of\s+', _numToken, _parenToken, r'(months?|years?)\b'].join(), caseSensitive: false);
final _percentRe = RegExp(r'(\d+(?:\.\d+)?)\s*(?:%|per\s?cent\b)', caseSensitive: false);
final _refundWithinRe = RegExp([r'\bwithin\s+', _numToken, _parenToken, r'(days?|weeks?|months?)\b'].join(), caseSensitive: false);
final _refundOnHandoverRe = RegExp(
    r'\bon\s+the\s+(?:same\s+)?(?:day|date)\b|\bat\s+the\s+time\s+of\s+(?:vacating|handing|handover|delivery|taking\s+over)|\b(?:on|upon)\s+(?:vacating|handover|handing\s+over|delivery)\b|\bsimultaneously\b|\bsame\s+day\b',
    caseSensitive: false);
final _monthsBeforeRentRe = RegExp(r"months?'?s?\s+(?:of\s+)?(?:the\s+)?(?:monthly\s+)?$", caseSensitive: false);

double? _rupeeNumber(String s) => double.tryParse(s.replaceAll(',', ''));

/// Days for a [_durationRe]-style match with groups (count, parenCount, unit)
/// starting at [g].
int? _matchDays(RegExpMatch m, int g) {
  final unit = m.group(g + 2);
  if (unit == null) return null;
  final n = _parseCount([m.group(g), m.group(g + 1)]);
  return n == null ? null : (n * _unitDays(unit)).round();
}

/// Terms plus the clause each was read from (for snippets).
class _Extraction {
  _Extraction(this.terms, this.evidence);
  final AgreementTerms terms;
  final Map<String, String> evidence;
}

_Extraction _extract(String norm) {
  final evidence = <String, String>{};
  final clauses = _clauses(norm);

  double? rent;
  for (final m in _rentAmountRe.allMatches(norm)) {
    if (_monthsBeforeRentRe.hasMatch(norm.substring(math.max(0, m.start - 16), m.start))) continue;
    if (_asDepositAfterRe.matchAsPrefix(norm, m.end) != null) continue; // that amount is the deposit
    rent = _rupeeNumber(m.group(1)!);
    if (rent != null) break;
  }
  rent ??= _rupeeNumber(_amountAsRentRe.firstMatch(norm)?.group(1) ?? '');
  var deposit = _rupeeNumber(
      _depositAmountRe.firstMatch(norm)?.group(1) ?? _amountAsDepositRe.firstMatch(norm)?.group(1) ?? '');
  if (deposit == null && rent != null) {
    final m = _depositMonthsAgreementRe.firstMatch(norm);
    final months = m == null ? null : _parseCount([m.group(1), m.group(2)]);
    if (months != null) deposit = months * rent;
  }

  int? lease;
  for (final m in _leasePeriodRe.allMatches(norm)) {
    if (_lockInWordRe.hasMatch(norm.substring(math.max(0, m.start - 12), m.start))) continue;
    final n = _parseCount([m.group(1), m.group(2)]);
    if (n == null) continue;
    lease = (m.group(3)!.toLowerCase().startsWith('year') ? n * 12 : n).round();
    break;
  }

  int? lockIn;
  for (final c in clauses.where(_lockInWordRe.hasMatch)) {
    final d = _durationRe.allMatches(c).map((m) => _matchDays(m, 1)).whereType<int>().firstOrNull;
    if (d != null) {
      lockIn = (d / 30).round();
      evidence['lockIn'] = c;
      break;
    }
  }

  int? tenantNotice, landlordNotice;
  for (final c in clauses) {
    if (_revisionWordRe.hasMatch(c) || RegExp(r'\b(?:enter|entry|inspect|visit|hours?)\b', caseSensitive: false).hasMatch(c)) {
      continue;
    }
    for (final m in _noticeDurationRe.allMatches(c)) {
      final days = _matchDays(m, 1) ?? _matchDays(m, 4);
      if (days == null) continue;
      final party = _partyBefore(c, m.start);
      if ((party == 'tenant' || party == 'both') && tenantNotice == null) {
        tenantNotice = days;
        evidence['tenantNotice'] = c;
      }
      if ((party == 'landlord' || party == 'both') && landlordNotice == null) {
        landlordNotice = days;
        evidence['landlordNotice'] = c;
      }
    }
  }

  double? escalation;
  int? revisionNotice;
  for (final c in clauses.where(_revisionWordRe.hasMatch)) {
    if (escalation == null && !RegExp(r'\b(?:interest|late|delay)', caseSensitive: false).hasMatch(c)) {
      final p = _percentRe.firstMatch(c);
      if (p != null) {
        escalation = double.parse(p.group(1)!);
        evidence['escalation'] = c;
      }
    }
    if (revisionNotice == null && _rentWordRe.hasMatch(c)) {
      final m = _noticeDurationRe.firstMatch(c);
      final days = m == null ? null : (_matchDays(m, 1) ?? _matchDays(m, 4));
      if (days != null) {
        revisionNotice = days;
        evidence['rentRevision'] = c;
      }
    }
  }

  int? refundDays;
  final depositRefundRe = RegExp(r'\b(?:deposit|security)\b', caseSensitive: false);
  final refundRe = RegExp(r'\b(?:refund|return|repa)', caseSensitive: false);
  for (final c in clauses.where((c) => depositRefundRe.hasMatch(c) && refundRe.hasMatch(c))) {
    final within = _refundWithinRe.firstMatch(c);
    final days = within == null ? null : _matchDays(within, 1);
    if (days != null || _refundOnHandoverRe.hasMatch(c)) {
      refundDays = days ?? 0;
      evidence['depositRefund'] = c;
      break;
    }
  }

  return _Extraction(
    AgreementTerms(
      rent: rent,
      deposit: deposit,
      tenantNoticeDays: tenantNotice,
      landlordNoticeDays: landlordNotice,
      lockInMonths: lockIn,
      escalationPct: escalation,
      leaseMonths: lease,
      depositRefundDays: refundDays,
      rentRevisionNoticeDays: revisionNotice,
    ),
    evidence,
  );
}

/// "give / to / ask / serve on (the) ..." right before a party word: that party
/// receives the notice rather than giving it.
final _recipientBeforeRe = RegExp(
    r'\b(?:to|give|giving|gives|given|serve|serving|serves|served|upon|on|ask|asking|asks|require|requiring|requires|notify|notifying|inform|informing)\s+(?:the\s+)?(?:said\s+)?$',
    caseSensitive: false);

/// Party ('tenant' | 'landlord' | 'both') giving the notice at [pos] in
/// [clause]: the closest party named before it, else the first one after it,
/// skipping recipients ("give the Licensee", "to the Licensor"); null when none.
/// Limitation: proximity plus a recipient-verb list, not grammar - "the Licensee
/// is entitled to notice from the Licensor" is read as the tenant's notice.
String? _partyBefore(String clause, int pos) {
  (int, String)? best;
  (int, String)? firstAfter;
  for (final (re, party) in [(_tenantWordRe, 'tenant'), (_landlordWordRe, 'landlord'), (_bothWordRe, 'both')]) {
    for (final m in re.allMatches(clause)) {
      if (_recipientBeforeRe.hasMatch(clause.substring(math.max(0, m.start - 24), m.start))) continue;
      if (m.start < pos) {
        if (best == null || m.start > best.$1) best = (m.start, party);
      } else if (firstAfter == null || m.start < firstAfter.$1) {
        firstAfter = (m.start, party);
      }
    }
  }
  return (best ?? firstAfter)?.$2;
}

/// Reads rent, deposit, notice periods, lock-in, escalation, lease length,
/// deposit refund days and rent-revision notice from raw agreement text.
/// Limitation: regex heuristics over English clauses; values written only in words
/// ("Rupees forty thousand") are not parsed.
AgreementTerms extractAgreementTerms(String text) => _extract(normalizeAgreementText(text)).terms;

/// Outcome of a computed check before it is turned into a [TrapFinding].
class _Outcome {
  const _Outcome(this.level, {this.snippet = '', this.detail, this.stateNote});
  final RiskLevel level;
  final String snippet;
  final String? detail;
  final String? stateNote;
}

/// Inputs available to computed checks.
class _ScanContext {
  _ScanContext(this.trap, this.text, this.extraction, this.rule);
  final AgreementTrap trap;
  final String text;
  final _Extraction extraction;
  final StateRule rule;
  AgreementTerms get terms => extraction.terms;
  String evidence(String key) => _clip(extraction.evidence[key] ?? '', 240);
}

typedef _ComputedCheck = _Outcome? Function(_ScanContext ctx);

final Map<String, _ComputedCheck> _computedChecks = {
  'asymmetricLockIn': (ctx) {
    final clauses = _clauses(ctx.text).where(_lockInWordRe.hasMatch).toList();
    if (clauses.isEmpty) return null;
    final mutual = clauses.where((c) => _mutualRe.hasMatch(c) || _landlordBoundRe.hasMatch(c)).firstOrNull;
    if (mutual != null) return _Outcome(RiskLevel.green, snippet: _clip(mutual, 240));
    final tenantOnly = clauses.where(_tenantWordRe.hasMatch).firstOrNull;
    if (tenantOnly == null) return null;
    final months = ctx.terms.lockInMonths;
    return _Outcome(ctx.trap.severity,
        snippet: _clip(tenantOnly, 240),
        detail: months == null ? null : 'Lock-in found: $months months, binding only on you.');
  },
  'asymmetricNotice': (ctx) {
    final tenant = ctx.terms.tenantNoticeDays;
    final landlord = ctx.terms.landlordNoticeDays;
    if (tenant == null || landlord == null) return null;
    if (landlord >= tenant) return _Outcome(RiskLevel.green, snippet: ctx.evidence('landlordNotice'));
    return _Outcome(ctx.trap.severity,
        snippet: ctx.evidence('landlordNotice'),
        detail: 'You must give $tenant days\' notice; the landlord only $landlord days.');
  },
  'escalationAbove10': (ctx) {
    final pct = ctx.terms.escalationPct;
    if (pct == null) return null;
    final shown = pct == pct.roundToDouble() ? pct.toInt().toString() : pct.toString();
    return pct > 10
        ? _Outcome(ctx.trap.severity, snippet: ctx.evidence('escalation'), detail: 'Escalation in the agreement: $shown%.')
        : _Outcome(RiskLevel.green, snippet: ctx.evidence('escalation'));
  },
  'registrationMissing': (ctx) {
    final rule = ctx.rule;
    final required = rule.registrationMandatory ||
        (rule.registrationRule == RegistrationRuleKind.above11Months && (ctx.terms.leaseMonths ?? 0) > 11);
    if (!required) return null;
    final cite = '${rule.registrationSection}: ${rule.registrationConsequence}';
    final m = ctx.trap.patterns.map((p) => p.firstMatch(ctx.text)).whereType<RegExpMatch>().firstOrNull;
    if (m != null) {
      return _Outcome(RiskLevel.green, snippet: _snippet(ctx.text, m.start, m.end), stateNote: rule.registrationSection);
    }
    return _Outcome(ctx.trap.severity,
        stateNote: cite, detail: 'Registration authority: ${rule.registrationAuthority}.');
  },
  'depositAboveCap': (ctx) {
    final rent = ctx.terms.rent;
    final deposit = ctx.terms.deposit;
    if (ctx.rule.depositCapMonths == null || rent == null || deposit == null || rent <= 0) return null;
    final check = StateRuleEngine(const []).depositCheck(ctx.rule, monthlyRent: rent, deposit: deposit);
    if (check.compliant) return _Outcome(RiskLevel.green, stateNote: check.message);
    return _Outcome(ctx.trap.severity,
        stateNote: check.message,
        detail: 'Deposit ${_rupees(deposit)} is ${check.depositMonths.toStringAsFixed(1)} months of rent; '
            'the cap allows ${_rupees(check.maxAllowed!)} (${ctx.rule.frameworkShort}).');
  },
  'rentRevisionNoticeShort': (ctx) {
    final required = ctx.rule.rentRevisionNoticeDays;
    final given = ctx.terms.rentRevisionNoticeDays;
    if (required == null || given == null) return null;
    if (given >= required) return _Outcome(RiskLevel.green, snippet: ctx.evidence('rentRevision'));
    return _Outcome(ctx.trap.severity,
        snippet: ctx.evidence('rentRevision'),
        detail: 'The agreement gives $given days; ${ctx.rule.frameworkShort} requires at least $required days.');
  },
  'depositRefundLate': (ctx) {
    final allowed = ctx.rule.depositRefundDays;
    final given = ctx.terms.depositRefundDays;
    if (allowed == null || given == null) return null;
    if (given <= allowed) return _Outcome(RiskLevel.green, snippet: ctx.evidence('depositRefund'), stateNote: ctx.rule.depositRefundText);
    return _Outcome(ctx.rule.mtaAdopted ? ctx.trap.severity : RiskLevel.amber,
        snippet: ctx.evidence('depositRefund'),
        stateNote: ctx.rule.depositRefundText,
        detail: 'The agreement allows $given days after vacating; the rule for ${ctx.rule.name} is '
            '${allowed == 0 ? 'refund on handover' : '$allowed days'}.');
  },
};

/// [text] from 80 chars before [start] to 80 chars after [end], with ellipses.
String _snippet(String text, int start, int end) {
  final s = math.max(0, start - 80);
  final e = math.min(text.length, end + 80);
  return '${s > 0 ? '...' : ''}${text.substring(s, e).trim()}${e < text.length ? '...' : ''}';
}

String? _stateNoteFor(String? key, StateRule rule) => switch (key) {
      'essentialServices' => rule.essentialServicesProtected ? rule.essentialServicesText : null,
      'entryNotice' => rule.entryNoticeHours == null
          ? null
          : '${rule.frameworkShort}: the landlord must give at least ${rule.entryNoticeHours} hours\' '
              'prior written notice before entering.',
      'depositRefund' => rule.depositRefundText,
      'disputeForum' => 'Disputes in ${rule.name} go to: ${rule.disputeForum}.',
      _ => null,
    };

/// Scans agreement text against the JSON trap catalogue and state rules.
class AgreementTrapScanner {
  AgreementTrapScanner(this.traps, {this.version = ''});

  /// Parses agreement_traps.json. Throws [FormatException] on duplicate ids,
  /// invalid regexes or unknown modes/computed checks/stateNote keys.
  factory AgreementTrapScanner.fromJsonString(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    final traps = [for (final t in j['traps'] as List) AgreementTrap.fromJson((t as Map).cast<String, dynamic>())];
    final seen = <String>{};
    for (final t in traps) {
      if (!seen.add(t.id)) throw FormatException('Duplicate trap id ${t.id}');
    }
    return AgreementTrapScanner(traps, version: j['version'] as String? ?? '');
  }

  final List<AgreementTrap> traps;
  final String version;

  /// Scans [text] (OCR, pasted or [extractPdfText] output) for the state [rule].
  ///
  /// Present-mode traps report the first clause that matches a pattern and no
  /// `unless` regex (requireAll applies to the whole text); absent-mode traps
  /// report a missing protective clause (or green when found); computed traps
  /// apply state law (deposit cap, registration, refund and revision timelines)
  /// to the extracted [AgreementTerms]. Blank text yields a report with no
  /// findings. [now] stamps [ScanReport.scannedAt].
  ScanReport scan(String text, StateRule rule, {DateTime? now}) {
    final norm = normalizeAgreementText(text);
    final extraction = _extract(norm);
    final clauses = _clauseSpans(norm);
    final findings = <TrapFinding>[];
    if (norm.isNotEmpty) {
      for (final trap in traps.where((t) => t.appliesTo(rule.code))) {
        final f = _evaluate(trap, norm, clauses, extraction, rule);
        if (f != null) findings.add(f);
      }
    }
    return ScanReport(
      findings: _bySeverity(findings, (f) => f.severity),
      terms: extraction.terms,
      stateCode: rule.code,
      scannedAt: now ?? DateTime.now(),
      trapsVersion: version,
    );
  }

  TrapFinding? _evaluate(
      AgreementTrap trap, String norm, List<(int, String)> clauses, _Extraction extraction, StateRule rule) {
    RegExpMatch? firstMatch() => trap.patterns.map((p) => p.firstMatch(norm)).whereType<RegExpMatch>().firstOrNull;
    final required = trap.requireAll.every((r) => r.hasMatch(norm));
    final gated = !required || trap.unless.any((r) => r.hasMatch(norm));
    TrapFinding finding(RiskLevel level, {String snippet = '', String? detail, String? stateNote}) => TrapFinding(
          trapId: trap.id,
          title: level == RiskLevel.green ? (trap.greenTitle ?? trap.title) : trap.title,
          severity: level,
          category: trap.category,
          explanation: detail == null ? trap.explanation : '${trap.explanation} $detail',
          amendment: level == RiskLevel.green ? '' : trap.amendment,
          snippet: snippet,
          stateNote: stateNote ?? _stateNoteFor(trap.stateNote, rule),
        );

    switch (trap.mode) {
      case TrapMode.present:
        // `unless` is checked per clause, so a protective sentence elsewhere
        // cannot hide a trap; requireAll stays document-wide.
        if (!required) return null;
        for (final (start, clause) in clauses) {
          if (trap.unless.any((r) => r.hasMatch(clause))) continue;
          final m = trap.patterns.map((p) => p.firstMatch(clause)).whereType<RegExpMatch>().firstOrNull;
          if (m != null) return finding(trap.severity, snippet: _snippet(norm, start + m.start, start + m.end));
        }
        return null;
      case TrapMode.absent:
        if (gated) return null;
        final m = firstMatch();
        if (m == null) return finding(trap.severity);
        return trap.greenTitle == null ? null : finding(RiskLevel.green, snippet: _snippet(norm, m.start, m.end));
      case TrapMode.computed:
        final o = _computedChecks[trap.computed]!(_ScanContext(trap, norm, extraction, rule));
        if (o == null || (o.level == RiskLevel.green && trap.greenTitle == null)) return null;
        return finding(o.level, snippet: o.snippet, detail: o.detail, stateNote: o.stateNote);
    }
  }

  /// Polite WhatsApp text proposing [finding]'s amendment to the landlord.
  /// Throws [ArgumentError] for a finding without an amendment (green findings).
  static String buildAmendmentMessage(TrapFinding finding, {String? landlordName}) {
    if (finding.amendment.isEmpty) {
      throw ArgumentError.value(finding.trapId, 'finding', 'has no amendment (green finding)');
    }
    final name = landlordName?.trim().isNotEmpty ?? false ? landlordName!.trim() : 'Sir/Madam';
    final note = finding.stateNote == null ? '' : ' (${finding.stateNote})';
    return [
      'Hi $name,',
      '',
      'Thank you for sharing the draft agreement. Before signing, I would like to request one change regarding '
          '"${finding.title}".',
      '',
      '${finding.explanation}$note',
      '',
      'Could we please use this clause instead:',
      '"${finding.amendment}"',
      '',
      'Happy to discuss. Thank you!',
    ].join('\n');
  }

  /// The whole report as one compact negotiation message: every red (and, when
  /// [includeAmber], amber) finding's title with its amendment, numbered.
  /// When nothing needs changing, returns a short "happy to sign" note.
  static String buildNegotiationMessage(
    ScanReport report, {
    String? landlordName,
    String? tenantName,
    String? flatLabel,
    bool includeAmber = true,
  }) {
    final name = landlordName?.trim().isNotEmpty ?? false ? landlordName!.trim() : 'Sir/Madam';
    final flat = flatLabel?.trim().isNotEmpty ?? false ? ' for ${flatLabel!.trim()}' : '';
    final asks = report.findings
        .where((f) =>
            f.amendment.isNotEmpty &&
            (f.severity == RiskLevel.red || (includeAmber && f.severity == RiskLevel.amber)))
        .toList();
    final sign = tenantName?.trim().isNotEmpty ?? false ? '\n${tenantName!.trim()}' : '';
    if (asks.isEmpty) {
      return 'Hi $name,\n\nI have gone through the draft agreement$flat and it looks fair to me. '
          'Happy to go ahead with signing. Thank you!$sign';
    }
    final sb = StringBuffer()
      ..writeln('Hi $name,')
      ..writeln()
      ..writeln('Thank you for sharing the draft agreement$flat. I have gone through it and would like '
          'these changes before signing:')
      ..writeln();
    for (var i = 0; i < asks.length; i++) {
      sb.writeln('${i + 1}. ${asks[i].title}: "${asks[i].amendment}"');
    }
    sb
      ..writeln()
      ..write('Everything else looks fine. Please let me know if these are okay so we can finalise. Thank you!$sign');
    return sb.toString();
  }
}
