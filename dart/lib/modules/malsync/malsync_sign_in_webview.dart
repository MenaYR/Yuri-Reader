import 'dart:async';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:mangayomi_core/utils/app_globals.dart';

/// Runs a sign-in whose answer returns to another site's address: the page is
/// opened in a web view the app controls, and the first navigation to
/// [redirectUri], the address the bridge named, is caught before that site
/// loads.
///
/// Linux has no in-app embedded web view here, so it opens the plugin's own
/// window and reads the address it is on; every other platform uses the
/// in-app web view page.
class MalSyncSignInWebView {
  const MalSyncSignInWebView._();

  static Future<String?> open(
    BuildContext context, {
    required String url,
    required String redirectUri,
    required Duration limit,
    String title = 'Sign in to MyAnimeList',
  }) async {
    if (Platform.isLinux) {
      return _runDesktop(
        url: url,
        redirectUri: redirectUri,
        limit: limit,
        title: title,
      );
    }
    if (!context.mounted) return null;
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _SignInWebViewPage(
          url: url,
          redirectUri: redirectUri,
          title: title,
        ),
      ),
    );
  }

  static Future<String?> _runDesktop({
    required String url,
    required String redirectUri,
    required Duration limit,
    required String title,
  }) async {
    final done = Completer<String?>();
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
    final poll = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (done.isCompleted) return;
      try {
        final href =
            (await webview.evaluateJavaScript('location.href'))?.toString() ??
            '';
        if (href.startsWith(redirectUri) && !done.isCompleted) {
          done.complete(href);
        }
      } catch (_) {
        // The page may still be loading or the window may already be closing;
        // the next tick tries again until the timeout or close completes.
      }
    });

    try {
      unawaited(webview.launch(url));
      return await done.future;
    } finally {
      poll.cancel();
      timeout.cancel();
      await close();
    }
  }
}

class _SignInWebViewPage extends StatefulWidget {
  const _SignInWebViewPage({
    required this.url,
    required this.redirectUri,
    required this.title,
  });

  final String url;
  final String redirectUri;
  final String title;

  @override
  State<_SignInWebViewPage> createState() => _SignInWebViewPageState();
}

class _SignInWebViewPageState extends State<_SignInWebViewPage> {
  bool _finished = false;

  void _finish(String url) {
    if (_finished) return;
    _finished = true;
    if (mounted) Navigator.of(context).pop(url);
  }

  void _check(Object? url) {
    final text = url?.toString() ?? '';
    if (text.startsWith(widget.redirectUri)) _finish(text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: InAppWebView(
        webViewEnvironment: webViewEnvironment,
        initialUrlRequest: URLRequest(url: WebUri(widget.url)),
        shouldOverrideUrlLoading: (controller, action) async {
          final url = action.request.url?.toString() ?? '';
          if (url.startsWith(widget.redirectUri)) {
            _finish(url);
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
