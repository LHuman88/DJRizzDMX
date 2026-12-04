import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A plain HTTP response.
class HttpResult {
  const HttpResult(this.status, this.body, [this.headers = const {}]);
  final int status;
  final String body;
  final Map<String, String> headers;

  bool get ok => status >= 200 && status < 300;
  Object? get json => body.isEmpty ? null : jsonDecode(body);
}

/// Sends one HTTP request. Swappable so the Spotify and Claude clients can
/// be tested without the network.
typedef HttpTransport = Future<HttpResult> Function(
  String method,
  Uri url, {
  Map<String, String> headers,
  String? body,
  Duration timeout,
});

/// The default transport, on dart:io (works on Windows, macOS and iPad).
Future<HttpResult> ioTransport(
  String method,
  Uri url, {
  Map<String, String> headers = const {},
  String? body,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.openUrl(method, url).timeout(timeout);
    headers.forEach(req.headers.set);
    if (body != null) {
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final text = await res.transform(utf8.decoder).join().timeout(timeout);
    final out = <String, String>{};
    res.headers.forEach((k, v) => out[k] = v.join(','));
    return HttpResult(res.statusCode, text, out);
  } finally {
    client.close(force: true);
  }
}
