import 'dart:typed_data';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../platform/app_files.dart';

/// PDFs protected by an "open" password (Martin, 2026-12-16: Adobe opens them,
/// ProDFOS must too). The person types the password once; ProDFOS keeps an
/// unlocked copy in memory for this session only, so the viewer, printing, the
/// editor and the tools all work. The file on disk is never changed.
class PdfLock {
  PdfLock._();

  static final Map<String, Uint8List> _unlocked = {};

  /// True when the PDF cannot be opened without a password.
  static bool needsPassword(Uint8List bytes) {
    try {
      PdfDocument(inputBytes: bytes).dispose();
      return false;
    } catch (e) {
      final m = '$e'.toLowerCase();
      return m.contains('password') || m.contains('encrypt');
    }
  }

  /// The same PDF without its password, or null if [password] is wrong.
  static Uint8List? unlock(Uint8List bytes, String password) {
    final PdfDocument doc;
    try {
      doc = PdfDocument(inputBytes: bytes, password: password);
    } catch (_) {
      return null;
    }
    try {
      doc.security.userPassword = '';
      doc.security.ownerPassword = '';
      return Uint8List.fromList(doc.saveSync());
    } finally {
      doc.dispose();
    }
  }

  /// Keeps the unlocked copy of [path] for this session.
  static void remember(String path, Uint8List unlocked) => _unlocked[path] = unlocked;

  /// The unlocked copy of [path] if the password was given, else the file.
  static Future<Uint8List> read(String path) async => _unlocked[path] ?? await AppFiles.readBytes(path);
}
