import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:prodfos/core/services/pdf_lock.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

void main() {
  final aes = File('test/fixtures/locked_aes256.pdf').readAsBytesSync();
  final rc4 = File('test/fixtures/locked_rc4.pdf').readAsBytesSync();
  final ownerOnly = File('test/fixtures/owner_only.pdf').readAsBytesSync();
  final plain = File('test/fixtures/plain.pdf').readAsBytesSync();

  test('plain and owner-only PDFs open without a password', () {
    expect(PdfLock.needsPassword(plain), isFalse);
    expect(PdfLock.needsPassword(ownerOnly), isFalse);
  });

  for (final (name, bytes) in [('AES-256', aes), ('RC4-128', rc4)]) {
    test('$name: asks, refuses a wrong password, opens with the right one', () {
      expect(PdfLock.needsPassword(bytes), isTrue);
      expect(PdfLock.unlock(bytes, 'wrong'), isNull);
      final open = PdfLock.unlock(bytes, 'prodfos');
      expect(open, isNotNull);
      expect(PdfLock.needsPassword(open!), isFalse);
      final doc = PdfDocument(inputBytes: open);
      expect(doc.pages.count, greaterThan(0));
      doc.dispose();
    });
  }

  test('protect: the copy asks for the new password and opens with it', () {
    final locked = PdfLock.protect(plain, 'abcd1234');
    expect(PdfLock.needsPassword(locked), isTrue);
    expect(PdfLock.unlock(locked, 'nope'), isNull);
    final open = PdfLock.unlock(locked, 'abcd1234');
    expect(open, isNotNull);
    expect(PdfLock.needsPassword(open!), isFalse);
  });

  test('change: an unlocked PDF can get a new password', () {
    final open = PdfLock.unlock(aes, 'prodfos')!;
    final relocked = PdfLock.protect(open, 'nouveau');
    expect(PdfLock.unlock(relocked, 'prodfos'), isNull);
    expect(PdfLock.unlock(relocked, 'nouveau'), isNotNull);
  });
}
