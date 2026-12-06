// On-device persistence. Hive boxes on Android/iOS, IndexedDB on Web (hive_ce handles both).
// Nothing here ever touches the network.
import 'dart:convert';
import 'dart:typed_data';

import 'package:hive_ce_flutter/hive_ce_flutter.dart';

/// JSON documents (one per feature) + binary blobs (photos, ID scans).
abstract class LocalStore {
  Map<String, dynamic>? readJson(String key);
  Future<void> writeJson(String key, Map<String, dynamic> value);
  Uint8List? readBlob(String id);
  Future<void> writeBlob(String id, Uint8List bytes);
  Future<void> deleteBlob(String id);

  /// Approximate bytes held in blobs (shown in Settings > Privacy).
  int get blobBytes;
  int get blobCount;

  /// Wipes every document and blob on this device.
  Future<void> clearAll();
}

class HiveLocalStore implements LocalStore {
  HiveLocalStore._(this._docs, this._blobs);

  final Box<String> _docs;
  final Box<Uint8List> _blobs;

  static Future<HiveLocalStore> open() async {
    await Hive.initFlutter('rentshield');
    final docs = await Hive.openBox<String>('rs_docs');
    final blobs = await Hive.openBox<Uint8List>('rs_blobs');
    return HiveLocalStore._(docs, blobs);
  }

  @override
  Map<String, dynamic>? readJson(String key) {
    final raw = _docs.get(key);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) => _docs.put(key, jsonEncode(value));

  @override
  Uint8List? readBlob(String id) => _blobs.get(id);

  @override
  Future<void> writeBlob(String id, Uint8List bytes) => _blobs.put(id, bytes);

  @override
  Future<void> deleteBlob(String id) => _blobs.delete(id);

  @override
  int get blobBytes => _blobs.values.fold(0, (sum, b) => sum + b.length);

  @override
  int get blobCount => _blobs.length;

  @override
  Future<void> clearAll() async {
    await _docs.clear();
    await _blobs.clear();
  }
}

/// Used by tests and as a fallback if storage cannot be opened (e.g. private browsing).
class MemoryLocalStore implements LocalStore {
  final _docs = <String, String>{};
  final _blobs = <String, Uint8List>{};

  @override
  Map<String, dynamic>? readJson(String key) {
    final raw = _docs[key];
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> writeJson(String key, Map<String, dynamic> value) async => _docs[key] = jsonEncode(value);

  @override
  Uint8List? readBlob(String id) => _blobs[id];

  @override
  Future<void> writeBlob(String id, Uint8List bytes) async => _blobs[id] = bytes;

  @override
  Future<void> deleteBlob(String id) async => _blobs.remove(id);

  @override
  int get blobBytes => _blobs.values.fold(0, (sum, b) => sum + b.length);

  @override
  int get blobCount => _blobs.length;

  @override
  Future<void> clearAll() async {
    _docs.clear();
    _blobs.clear();
  }
}
