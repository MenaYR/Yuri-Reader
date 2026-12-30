import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:mangayomi_core/utils/app_globals.dart';
import 'package:yuri_reader/services/yuri_sync/yuri_sync_service.dart';

/// What a sign-in web view hands back: the redirect address a service came
/// back on, or the email and password read out of a service's own form.
class MalSyncSignInResult {
  const MalSyncSignInResult.callback(String this.callbackUrl)
    : email = null,
      password = null;

  const MalSyncSignInResult.credentials({
    required String this.email,
    required String this.password,
  }) : callbackUrl = null;

  final String? callbackUrl;
  final String? email;
  final String? password;
}

/// One sign-in against the bridge, shared by List Sync and MAL-Sync settings:
/// ask the bridge how to sign in, show that in the app's web view, then hand
/// the answer back to the bridge.
///
/// A redirect service answers with an address and a return address; the web
/// view catches the return. Kitsu answers with a form page instead; the web
/// view shows that page, reads the email and password when its button is
/// pressed, and never puts them in an address.
///
/// The returned map is the bridge's last answer, with `begin: true` when the
/// bridge refused to start the sign-in and `closed: true` when the web view
/// was closed or timed out without an answer.
Future<Map<String, dynamic>> runMalSyncSignIn(
  BuildContext context, {
  required String provider,
  required String title,
  Duration limit = const Duration(seconds: 90),
}) async {
  final begin = await YuriSyncService().authBegin(provider);
  final refusal = _nonEmpty(begin['error']);
  if (refusal != null) return {...begin, 'begin': true};

  final state = _nonEmpty(begin['state']);
  if (state == null) {
    return {'error': 'Could not start the sign-in.', 'begin': true};
  }

  final html = _nonEmpty(begin['html']);
  if (html != null) {
    if (!context.mounted) return {'closed': true};
    final result = await MalSyncSignInWebView.open(
      context,
      html: html,
      limit: limit,
      title: title,
    );
    final email = result?.email;
    final password = result?.password;
    if (email == null || password == null) return {'closed': true};
    return YuriSyncService().authComplete(
      provider: provider,
      state: state,
      email: email,
      password: password,
    );
  }

  final url = _nonEmpty(begin['url']);
  final redirectUri = _nonEmpty(begin['redirectUri']);
  if (url == null || redirectUri == null) {
    return {'error': 'Cannot sign in here.', 'begin': true};
  }
  if (!context.mounted) return {'closed': true};
  final result = await MalSyncSignInWebView.open(
    context,
    url: url,
    redirectUri: redirectUri,
    limit: limit,
    title: title,
  );
  final callbackUrl = result?.callbackUrl;
  if (callbackUrl == null) return {'closed': true};
  return YuriSyncService().authComplete(
    provider: provider,
    callbackUrl: callbackUrl,
    state: state,
  );
}

String? _nonEmpty(Object? value) {
  final text = '${value ?? ''}'.trim();
  return text.isEmpty ? null : text;
}

/// Runs a sign-in in a web view the app controls: either a service's own page
/// whose answer returns to [redirectUri], or a form page supplied as [html].
///
/// Linux opens the plugin's own window and reads the page's address or form
/// result; every other platform uses the in-app web view page.
class MalSyncSignInWebView {
  const MalSyncSignInWebView._();

  static const _pollInterval = Duration(milliseconds: 400);

  static Future<MalSyncSignInResult?> open(
    BuildContext context, {
    String? url,
    String? redirectUri,
    String? html,
    required Duration limit,
    String title = 'Sign in',
  }) async {
    if (Platform.isLinux) {
      return _runDesktop(
        url: url,
        redirectUri: redirectUri,
        html: html,
        limit: limit,
        title: title,
      );
    }
    if (!context.mounted) return null;
    return Navigator.of(context).push<MalSyncSignInResult>(
      MaterialPageRoute(
        builder: (_) => _SignInWebViewPage(
          url: url,
          redirectUri: redirectUri,
          html: html,
          limit: limit,
          title: title,
        ),
      ),
    );
  }

  static Future<MalSyncSignInResult?> _runDesktop({
    required String? url,
    required String? redirectUri,
    required String? html,
    required Duration limit,
    required String title,
  }) async {
    final done = Completer<MalSyncSignInResult?>();
    File? formFile;
    String? target = url;
    if (html != null) {
      try {
        formFile = File(
          '${Directory.systemTemp.path}/yuri_malsync_login_'
          '${DateTime.now().microsecondsSinceEpoch}.html',
        );
        await formFile.writeAsString(_withFormCapture(html));
        target = Uri.file(formFile.path).toString();
      } catch (error) {
        debugPrint('[MalsyncSignIn] could not write the sign-in form: $error');
        return null;
      }
    } else if (url == null || redirectUri == null) {
      return null;
    }
    final Webview webview;
    try {
      webview = await WebviewWindow.create(
        configuration: CreateConfiguration(
          title: title,
          titleBar: const TitleBarOptions(
            showNavigation: true,
            showReload: true,
            showTitle: true,
            showHost: true,
          ),
          windowWidth: 900,
          windowHeight: 720,
        ),
      );
    } catch (error) {
      debugPrint('[MalsyncSignIn] could not open the sign-in window: $error');
      await _deleteTemp(formFile);
      return null;
    }

    var closed = false;
    Future<void> close() async {
      if (closed) return;
      closed = true;
      try {
        await webview.close();
      } catch (_) {}
    }

    webview.onClose.whenComplete(() {
      closed = true;
      if (!done.isCompleted) done.complete(null);
    });

    final timeout = Timer(limit, () {
      if (!done.isCompleted) done.complete(null);
    });
    final poll = Timer.periodic(_pollInterval, (_) async {
      if (done.isCompleted) return;
      try {
        if (html != null) {
          final raw = await webview.evaluateJavaScript('window.__yuriAuthForm');
          final result = _formResult(raw);
          if (result != null && !done.isCompleted) done.complete(result);
          return;
        }
        final href =
            (await webview.evaluateJavaScript('location.href'))?.toString() ??
            '';
        if (href.startsWith(redirectUri!) && !done.isCompleted) {
          done.complete(MalSyncSignInResult.callback(href));
        }
      } catch (_) {
        // The page may still be loading or the window may already be closing;
        // the next tick tries again until the timeout or close completes.
      }
    });

    try {
      unawaited(webview.launch(target!));
      return await done.future;
    } finally {
      poll.cancel();
      timeout.cancel();
      await close();
      await _deleteTemp(formFile);
    }
  }

  static Future<void> _deleteTemp(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

class _SignInWebViewPage extends StatefulWidget {
  const _SignInWebViewPage({
    required this.url,
    required this.redirectUri,
    required this.html,
    required this.limit,
    required this.title,
  });

  final String? url;
  final String? redirectUri;
  final String? html;
  final Duration limit;
  final String title;

  @override
  State<_SignInWebViewPage> createState() => _SignInWebViewPageState();
}

class _SignInWebViewPageState extends State<_SignInWebViewPage> {
  bool _finished = false;
  InAppWebViewController? _controller;
  Timer? _poll;
  Timer? _timeout;

  bool get _isForm => widget.html != null;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(widget.limit, () => _finish(null));
    if (_isForm) {
      _poll = Timer.periodic(MalSyncSignInWebView._pollInterval, (_) async {
        if (_finished) return;
        final controller = _controller;
        if (controller == null) return;
        try {
          final raw = await controller.evaluateJavascript(
            source: "window.__yuriAuthForm ?? ''",
          );
          final result = _formResult(raw);
          if (result != null) _finish(result);
        } catch (_) {
          // The page may still be loading; the next tick tries again.
        }
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  void _finish(MalSyncSignInResult? result) {
    if (_finished) return;
    _finished = true;
    _poll?.cancel();
    _timeout?.cancel();
    if (mounted) Navigator.of(context).pop(result);
  }

  void _check(Object? url) {
    final redirectUri = widget.redirectUri;
    if (redirectUri == null) return;
    final text = url?.toString() ?? '';
    if (text.startsWith(redirectUri)) {
      _finish(MalSyncSignInResult.callback(text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final html = widget.html;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: InAppWebView(
        webViewEnvironment: webViewEnvironment,
        initialUrlRequest: html == null
            ? URLRequest(url: WebUri(widget.url!))
            : null,
        initialData: html == null
            ? null
            : InAppWebViewInitialData(data: _withFormCapture(html)),
        onWebViewCreated: (controller) => _controller = controller,
        shouldOverrideUrlLoading: (controller, action) async {
          final url = action.request.url?.toString() ?? '';
          final redirectUri = widget.redirectUri;
          if (redirectUri != null && url.startsWith(redirectUri)) {
            _finish(MalSyncSignInResult.callback(url));
            return NavigationActionPolicy.CANCEL;
          }
          return NavigationActionPolicy.ALLOW;
        },
        onLoadStart: (controller, url) => _check(url),
        onLoadStop: (controller, url) => _check(url),
        onUpdateVisitedHistory: (controller, url, isReload) => _check(url),
      ),
    );
  }
}

/// Adds a capture listener in front of the form's own button so a press reads
/// the two fields into `window.__yuriAuthForm` instead of submitting anywhere.
String _withFormCapture(String html) {
  const script = '''<script>
(function () {
  function capture(event) {
    var target = event.target;
    var button = target && target.closest
      ? target.closest('#mal-sync-button')
      : null;
    if (!button) return;
    var root = document.getElementById('mal-sync-login') || document;
    var email = root.querySelector('#email');
    var pass = root.querySelector('#pass');
    window.__yuriAuthForm = JSON.stringify({
      email: email ? email.value : '',
      password: pass ? pass.value : ''
    });
    event.preventDefault();
    event.stopImmediatePropagation();
  }
  document.addEventListener('click', capture, true);
  document.addEventListener('submit', function (event) {
    var target = event.target;
    if (target && target.closest && target.closest('#mal-sync-login')) {
      event.preventDefault();
    }
  }, true);
})();
</script>''';
  final lower = html.toLowerCase();
  final index = lower.lastIndexOf('</body>');
  if (index >= 0) {
    return '${html.substring(0, index)}$script${html.substring(index)}';
  }
  return '$html$script';
}

/// Parses the form value read back from the page, which may be the JSON string
/// the page stored or an already decoded map.
MalSyncSignInResult? _formResult(Object? raw) {
  Object? value = raw;
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty || text == 'null') return null;
    try {
      value = jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
  if (value is! Map) return null;
  final email = '${value['email'] ?? ''}';
  final password = '${value['password'] ?? ''}';
  if (email.isEmpty && password.isEmpty) return null;
  return MalSyncSignInResult.credentials(email: email, password: password);
}
