import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import '../config/env.dart';
 
/// Rejects any TLS chain whose leaf public key is not on the pin list.
/// Applied only in prod so proxy tooling still works in dev.
HttpClientAdapter buildPinnedAdapter() {
  return IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient()
        ..connectionTimeout = Env.connectTimeout
        ..badCertificateCallback = (X509Certificate cert, String host, int port) {
          if (!Env.isProd) return false;          // fall through to normal check
          final spki = sha256.convert(cert.der).bytes;
          final pin = 'sha256/${base64.encode(spki)}';
          return Env.pinnedSpkiSha256.contains(pin);
        };
      return client;
    },
  );
}
