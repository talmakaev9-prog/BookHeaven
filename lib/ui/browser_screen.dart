import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../core/settings.dart';
import '../web/http.dart';
import 'add_story_sheet.dart';
import 'widgets.dart';

/// In-app browser for signing in (AO3) and passing site checks yourself. The
/// app keeps only the session cookies, never the password, and never solves
/// CAPTCHAs on its own.
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key, required this.url});
  final Uri url;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  InAppWebViewController? _c;
  Uri? _current;
  double _progress = 0;

  static const _ao3Keep = {'_otwarchive_session', 'remember_user_token', 'user_credentials'};

  Future<void> _saveCookies() async {
    final u = _current ?? widget.url;
    final cookies = await CookieManager.instance().getCookies(url: WebUri(u.toString()));
    final isAo3 = u.host.endsWith('archiveofourown.org');
    final kept = cookies.where((c) => !isAo3 || _ao3Keep.contains(c.name)).map((c) => '${c.name}=${c.value}').join('; ');
    if (kept.isNotEmpty) {
      await Secrets.setSiteCookies(isAo3 ? 'ao3' : u.host, kept);
    }
    if (mounted) {
      toast(context, kept.isEmpty ? 'No session to keep' : 'Signed in for ${isAo3 ? 'AO3' : u.host}');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_current?.host ?? widget.url.host, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_ios_new, size: 18), onPressed: () => _c?.goBack()),
          IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: () => _c?.reload()),
          IconButton(
            tooltip: 'Download this story',
            icon: const Icon(Icons.download),
            onPressed: () {
              final u = _current;
              if (u == null) return;
              Navigator.pop(context);
              showAddStorySheet(context, initialUrl: u.toString());
            },
          ),
          TextButton(onPressed: _saveCookies, child: const Text('Done')),
        ],
        bottom: _progress < 1
            ? PreferredSize(preferredSize: const Size.fromHeight(2), child: LinearProgressIndicator(value: _progress, minHeight: 2))
            : null,
      ),
      body: InAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(widget.url.toString())),
        initialSettings: InAppWebViewSettings(
          userAgent: kUserAgent, // same as downloads, so a passed site check carries over
          javaScriptEnabled: true,
          thirdPartyCookiesEnabled: true,
        ),
        onWebViewCreated: (c) => _c = c,
        onLoadStop: (c, url) => setState(() => _current = url == null ? null : Uri.tryParse(url.toString())),
        onProgressChanged: (c, p) => setState(() => _progress = p / 100),
      ),
    );
  }
}

/// Opens the AO3 sign-in page.
Future<void> openAo3SignIn(BuildContext context) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BrowserScreen(url: Uri.parse('https://archiveofourown.org/users/login'))),
    );
