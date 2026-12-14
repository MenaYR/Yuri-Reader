import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi_core/services/external_browser.dart';

/// The app's half of a browser sign-in: it opens the address the bridge named
/// in the browser this app is set to, and waits on the port the bridge named
/// for that browser to come back.
///
/// A service hands its answer back in the address's fragment, and an ordinary
/// HTTP request never carries a fragment. The one page served here therefore
/// sends it back in the request that follows, and the whole address is then
/// returned. What is inside it, and whether it may be used, is the bridge's
/// business: nothing is read here, and nothing is stored here.
class BrowserCallback {
  const BrowserCallback._();

  /// The listener still waiting. A sign-in that never came back keeps its port,
  /// so the next attempt closes it before binding.
  static _Wait? _current;

  /// Opens [url] and returns the address the browser came back on, or null when
  /// the port is taken, the browser could not be opened, or [limit] ran out
  /// first.
  static Future<String?> wait({
    required String url,
    required int port,
    required Duration limit,
  }) async {
    // One sign-in at a time: the port can only be held by one listener, and the
    // one it belongs to is the answer this attempt is about to wait for.
    _current?.close();
    final attempt = _Wait(port: port, limit: limit);
    _current = attempt;
    try {
      return await attempt.run(url);
    } finally {
      if (identical(_current, attempt)) _current = null;
    }
  }
}

/// One waiting port: the listener, the address the browser first came back on,
/// and the answer being waited for.
class _Wait {
  _Wait({required this.port, required this.limit});

  final int port;
  final Duration limit;

  /// The path the served page answers on, so its own request is never taken for
  /// the service's.
  static const _answerPath = '/app-sign-in-answer';

  /// The page the service's return address is answered with. It hands the
  /// address's fragment back as it is, and reads nothing of it.
  static const _forwardingPage =
      '<!doctype html><html><head><meta charset="utf-8"></head><body>'
      '<p>You can close this window and return to the app.</p>'
      '<script>location.replace("'
      '$_answerPath'
      '?address=" + encodeURIComponent(location.hash));</script>'
      '</body></html>';

  /// The page after that: the answer has been taken, and there is nothing else
  /// for the browser to do.
  static const _donePage =
      '<!doctype html><html><head><meta charset="utf-8"></head><body>'
      '<p>You can close this window and return to the app.</p>'
      '</body></html>';

  final Completer<String?> _answer = Completer<String?>();
  HttpServer? _server;
  Timer? _timer;

  /// The address the browser came back on, before the fragment it carries is
  /// put back on the end of it.
  String? _returned;

  Future<String?> run(String url) async {
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    } catch (error) {
      debugPrint('[BrowserCallback] cannot listen on port $port: $error');
      return null;
    }
    _server = server;
    final subscription = server.listen(
      _serve,
      onError: (Object error) {
        debugPrint('[BrowserCallback] the port stopped listening: $error');
        _complete(null);
      },
    );
    final timer = Timer(limit, () => _complete(null));
    _timer = timer;
    try {
      if (!await ExternalBrowser.open(url)) {
        debugPrint('[BrowserCallback] could not open $url');
        return null;
      }
      return await _answer.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  /// Stops waiting on a listener another attempt is replacing: its port goes
  /// back, and whoever waited on it is told there is no answer.
  void close() {
    _complete(null);
    final server = _server;
    if (server != null) unawaited(server.close(force: true));
  }

  void _complete(String? address) {
    if (_answer.isCompleted) return;
    _timer?.cancel();
    _answer.complete(address);
  }

  /// One request from the browser. The first is the service's own return
  /// address, whose page sends the fragment back; the one it then sends is the
  /// answer, and the whole address is handed on.
  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.html;
    try {
      if (request.uri.path == _answerPath) {
        final fragment = request.uri.queryParameters['address'] ?? '';
        final returned = _returned;
        // A service that answers in the fragment (a token) puts nothing in the
        // address's query, so the fragment is the whole answer. A service that
        // answers in the query (a code) already has it there, and sends no
        // fragment; the address as it came back is that answer.
        _complete(returned == null ? null : '$returned$fragment');
        response.write(_donePage);
      } else if (request.uri.path == '/favicon.ico') {
        response.statusCode = HttpStatus.noContent;
      } else {
        _returned = request.requestedUri.toString();
        response.write(_forwardingPage);
      }
    } finally {
      await response.close();
    }
  }
}
