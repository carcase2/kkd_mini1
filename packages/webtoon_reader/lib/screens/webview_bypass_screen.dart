import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../constants.dart';
import '../models/series.dart';
import '../utils/site_url.dart';
import '../utils/webview_settings.dart';
import '../services/webview_scripts.dart';
import '../services/webtoon_fetcher.dart';

class WebViewBypassScreen extends StatefulWidget {
  const WebViewBypassScreen({
    super.key,
    required this.url,
    required this.extractJs,
    required this.hint,
  });

  final String url;
  final String extractJs;
  final String hint;

  @override
  State<WebViewBypassScreen> createState() => _WebViewBypassScreenState();
}

class _WebViewBypassScreenState extends State<WebViewBypassScreen> {
  final _fetcher = WebtoonFetcher();
  InAppWebViewController? _controller;
  var _loading = true;
  var _cloudflare = false;
  var _extracting = false;
  var _httpExtractSucceeded = false;
  var _showWebView = true;
  String? _statusMessage;
  int? _pageTotal;
  Timer? _challengePoll;
  var _pollBusy = false;
  var _autoExtractTried = false;
  var _blankChallengeTicks = 0;
  var _sawChallenge = false;
  var _pageSeen = false;
  String? _host;

  /// 가져오는 대상의 이름입니다. 버튼과 단계 이름에 같은 말을 씁니다.
  String get _targetLabel {
    if (_isImageExtract) return '이미지';
    if (_isChapterExtract) return '회차 목록';
    if (_isTitleExtract) return '제목';
    return '페이지';
  }

  String get _targetObject =>
      _isImageExtract || _isTitleExtract || _isChapterExtract
          ? '$_targetLabel${_isChapterExtract || _isTitleExtract ? '을' : '를'}'
          : '페이지를';

  /// 0: 사이트 접속, 1: 사람 확인, 2: 가져오기
  int get _step {
    if (_extracting) return 2;
    if (_cloudflare) return 1;
    if (_pageSeen && (!_loading || _sawChallenge)) return 2;
    return 0;
  }
  var _reloadedBlankChallenge = false;

  /// 회차 목록·제목은 페이지가 뜨면 버튼 없이 바로 읽을 수 있습니다.
  bool get _canAutoExtract => _isChapterExtract || _isTitleExtract;

  bool get _isImageExtract => widget.extractJs.contains('AWR_EXTRACT_IMAGES');
  bool get _isChapterExtract => widget.extractJs.contains('AWR_EXTRACT_CHAPTERS');
  bool get _isTitleExtract => widget.extractJs.contains('AWR_EXTRACT_TITLE');

  String get _effectiveUrl {
    var normalized = Series.normalizeUrl(widget.url);
    final host = Uri.tryParse(normalized)?.host;
    if (host != null && AppConstants.blockedFetchHosts.contains(host)) {
      normalized = SiteUrl.rewriteHost(
        normalized,
        host,
        AppConstants.defaultSiteOrigin,
      );
    }
    return normalized;
  }

  @override
  void initState() {
    super.initState();
    if (_isChapterExtract) {
      _showWebView = false;
      _loading = true;
      _statusMessage = '회차 목록 확인 중...';
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final ok = await _tryHttpChapterExtract(popOnSuccess: true);
        if (!mounted) return;
        if (ok) return;
        setState(() {
          _showWebView = true;
          _loading = true;
          _statusMessage = '브라우저로 페이지를 여는 중...';
        });
      });
    }
  }

  Future<bool> _tryHttpChapterExtract({required bool popOnSuccess}) async {
    if (_httpExtractSucceeded) return true;

    final result = await _fetcher.fetchChapterListViaHttp(_effectiveUrl);
    if (!mounted) return false;
    if (result == null || result.chapters.isEmpty) return false;
    if (!popOnSuccess) return true;

    _httpExtractSucceeded = true;
    Navigator.of(context).pop(_fetcher.encodeChapterListJson(result));
    return true;
  }

  String get _defaultReadyMessage {
    if (_isImageExtract) {
      if (_pageTotal != null && _pageTotal! > 0) {
        return '이 회차는 약 $_pageTotal장입니다. 끝까지 스크롤한 뒤 아래 버튼을 눌러 주세요';
      }
      return '만화가 보이면 끝까지 스크롤한 뒤 아래 버튼을 눌러 주세요';
    }
    if (_isChapterExtract) {
      return '제목·회차 목록이 보이면 아래 버튼을 눌러 주세요';
    }
    if (_isTitleExtract) {
      return '제목이 보이면 아래 버튼을 눌러 주세요';
    }
    return '페이지가 보이면 아래 아래 버튼을 눌러 주세요';
  }

  @override
  void dispose() {
    _challengePoll?.cancel();
    super.dispose();
  }

  /// 사람 확인 화면이 떠 있는 동안 통과했는지 주기적으로 살핍니다.
  /// 통과 후 페이지 로드 이벤트가 오지 않는 경우에도 멈추지 않게 합니다.
  void _watchChallenge(bool active) {
    if (!active) {
      _challengePoll?.cancel();
      _challengePoll = null;
      return;
    }
    _challengePoll ??= Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || _extracting || _pollBusy) return;
      _pollBusy = true;
      try {
        await _refreshPageState(fromPoll: true);
      } catch (_) {
      } finally {
        _pollBusy = false;
      }
    });
  }

  /// 확인 화면이 내용 없이 하얗게 멈추는 경우가 있습니다.
  /// 그러면 사람이 누를 것이 없으므로 한 번 다시 불러옵니다.
  Future<bool> _reloadIfChallengeBlank(
    InAppWebViewController controller,
  ) async {
    if (_reloadedBlankChallenge) return false;
    Object? visible;
    try {
      visible = await controller.evaluateJavascript(
        source:
            '((document.body && document.body.innerText) || "").trim().length',
      );
    } catch (_) {
      return false;
    }
    if (visible is! num || visible > 0) {
      _blankChallengeTicks = 0;
      return false;
    }
    _blankChallengeTicks++;
    if (_blankChallengeTicks < 4) return false;
    _reloadedBlankChallenge = true;
    _blankChallengeTicks = 0;
    if (!mounted) return false;
    setState(() {
      _loading = true;
      _statusMessage = '확인 화면이 뜨지 않아 다시 불러오는 중...';
    });
    await controller.reload();
    return true;
  }

  Future<void> _refreshPageState({bool fromPoll = false}) async {
    final controller = _controller;
    if (controller == null) return;

    final html = await controller.getHtml();
    final cloudflare = WebViewScripts.isCloudflareHtml(html);
    final notFound = WebViewScripts.isNextNotFoundHtml(html);

    if (!mounted) return;
    _watchChallenge(cloudflare);
    if (cloudflare && fromPoll && await _reloadIfChallengeBlank(controller)) {
      return;
    }
    if (!cloudflare) _blankChallengeTicks = 0;
    if (!mounted) return;
    // 확인 화면이 그대로면 화면을 다시 그릴 필요가 없습니다.
    if (fromPoll && cloudflare && _cloudflare) return;
    setState(() {
      _cloudflare = cloudflare;
      _loading = false;
      _pageSeen = true;
      if (cloudflare) _sawChallenge = true;
      _statusMessage = cloudflare
          ? (_canAutoExtract
              ? '아래 화면에서 확인을 마쳐 주세요. 끝나면 $_targetObject 자동으로 가져옵니다.'
              : '아래 화면에서 확인을 마쳐 주세요. 끝나면 아래 버튼으로 $_targetObject 가져옵니다.')
          : notFound
              ? '회차 목록을 HTTP로 불러오는 중...'
              : _defaultReadyMessage;
    });

    final pageReady = _isChapterExtract
        ? (html?.contains('ep-row-v2-link') ?? false)
        : (_isTitleExtract && !fromPoll);
    if (!cloudflare &&
        !notFound &&
        pageReady &&
        !_autoExtractTried &&
        !_extracting) {
      _autoExtractTried = true;
      await _extract();
      return;
    }

    if (notFound && _isChapterExtract && !_cloudflare) {
      final ok = await _tryHttpChapterExtract(popOnSuccess: true);
      if (ok) return;
      if (!mounted || _extracting) return;
      setState(() {
        _statusMessage = 'Not Found 화면이어도 회차를 찾는 중...';
      });
      await _extract();
      return;
    }
  }

  Future<void> _detectPageTotal() async {
    final controller = _controller;
    if (controller == null || !_isImageExtract) return;
    try {
      final result = await controller.evaluateJavascript(
        source: WebViewScripts.detectPageTotal,
      );
      final map =
          Map<String, dynamic>.from(jsonDecode(result.toString()) as Map);
      final total = (map['pageTotal'] as num?)?.toInt() ?? 0;
      if (!mounted || total <= 0) return;
      setState(() {
        _pageTotal = total;
        if (!_cloudflare && !_loading) {
          _statusMessage = _defaultReadyMessage;
        }
      });
    } catch (_) {}
  }

  Future<void> _scrollImagesUntilReady(InAppWebViewController controller) async {
    await controller.evaluateJavascript(
      source: 'window.__awrCollectedUrls = []; window.__awrScrollStep = 0;',
    );

    for (var burst = 0; burst < 5; burst++) {
      await controller.evaluateJavascript(
        source: WebViewScripts.scrollToBottomViaSiteButton,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    var lastCollected = 0;
    var stableSteps = 0;
    const maxSteps = 180;

    for (var step = 0; step < maxSteps; step++) {
      if (!mounted) return;
      setState(() {
        _statusMessage = _pageTotal != null && _pageTotal! > 0
            ? '이미지 로딩 중... ($lastCollected/$_pageTotal장)'
            : '이미지 로딩 중... (${step + 1}/$maxSteps)';
      });

      final result = await controller.evaluateJavascript(
        source: WebViewScripts.scrollCollectStep,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));

      var collected = 0;
      try {
        final data = jsonDecode(result.toString()) as Map<String, dynamic>;
        collected = (data['collected'] as num?)?.toInt() ?? 0;
      } catch (_) {}

      if (step % 10 == 0) {
        await _detectPageTotal();
      }

      if (_pageTotal != null && _pageTotal! > 0 && collected >= _pageTotal!) {
        break;
      }

      if (collected == lastCollected) {
        stableSteps++;
      } else {
        stableSteps = 0;
      }
      lastCollected = collected;

      if (step > 40 && stableSteps >= 16) {
        if (_pageTotal == null || _pageTotal! <= 0 || collected >= _pageTotal!) {
          break;
        }
        stableSteps = 8;
      }
    }

    for (var burst = 0; burst < 5; burst++) {
      await controller.evaluateJavascript(
        source: WebViewScripts.scrollToBottomViaSiteButton,
      );
      await controller.evaluateJavascript(
        source: WebViewScripts.scrollCollectStep,
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }

    await _detectPageTotal();

    await controller.evaluateJavascript(
      source: WebViewScripts.pagerCollectAllImages,
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _detectPageTotal();
  }

  int? _pageTotalFromExtract(String rawJson) {
    try {
      dynamic decoded = jsonDecode(rawJson);
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is Map && decoded['pageTotal'] is num) {
        final total = (decoded['pageTotal'] as num).toInt();
        return total > 0 ? total : null;
      }
    } catch (_) {}
    return null;
  }

  int _urlCountFromExtract(String rawJson) {
    try {
      dynamic decoded = jsonDecode(rawJson);
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is Map && decoded['urls'] is List) {
        return (decoded['urls'] as List).length;
      }
      if (decoded is List) return decoded.length;
    } catch (_) {}
    return 0;
  }

  Future<void> _extract() async {
    final controller = _controller;
    if (controller == null || _extracting) return;

    setState(() {
      _extracting = true;
      _statusMessage = '데이터 읽는 중...';
    });

    try {
      final html = await _readCapturedHtml(controller);
      if (WebViewScripts.isCloudflareHtml(html)) {
        if (!mounted) return;
        setState(() {
          _extracting = false;
          _cloudflare = true;
          _statusMessage = '아직 사람 확인이 끝나지 않았습니다. 화면에서 확인을 완료해 주세요.';
        });
        _watchChallenge(true);
        return;
      }

      if (_isImageExtract) {
        await _scrollImagesUntilReady(controller);
      } else if (_isChapterExtract) {
        setState(() => _statusMessage = '제목·회차 목록 읽는 중...');
        if ((html?.contains('ep-row-v2-link') ?? false)) {
          await controller.evaluateJavascript(
            source: 'window.__awrCapturedHtml = ${jsonEncode(html)};',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }

      var result = await controller.evaluateJavascript(source: widget.extractJs);
      var text = result?.toString().trim();
      if (text == null || text.isEmpty || text == 'null') {
        if (_isChapterExtract) {
          final popped = await _tryHttpChapterExtract(popOnSuccess: true);
          if (popped) return;
        }
        if (text == null || text.isEmpty || text == 'null') {
          if (!mounted) return;
          setState(() {
            _extracting = false;
            _statusMessage = '데이터를 찾지 못했습니다. 페이지가 완전히 로드됐는지 확인해 주세요.';
          });
          return;
        }
      }

      if (_isImageExtract) {
        var urlCount = _urlCountFromExtract(text);
        var total = _pageTotalFromExtract(text) ?? _pageTotal;
        if (total != null && total > 0 && urlCount < total) {
          setState(() {
            _statusMessage = '마지막 장 찾는 중... ($urlCount/$total)';
          });
          await controller.evaluateJavascript(
            source: WebViewScripts.pagerCollectAllImages,
          );
          await Future<void>.delayed(const Duration(milliseconds: 800));
          await _detectPageTotal();

          final retryResult =
              await controller.evaluateJavascript(source: widget.extractJs);
          final retryText = retryResult?.toString().trim();
          if (retryText != null && retryText.isNotEmpty && retryText != 'null') {
            final retryCount = _urlCountFromExtract(retryText);
            if (retryCount >= urlCount) {
              text = retryText;
              urlCount = retryCount;
              total = _pageTotalFromExtract(retryText) ?? total;
            }
          }
        }

        if (total != null && total > 0 && urlCount < total) {
          if (!mounted) return;
          setState(() {
            _extracting = false;
            _pageTotal = total;
            _statusMessage =
                '$urlCount/$total장만 찾았습니다. ↓ 버튼으로 끝까지 간 뒤 다시 아래 버튼을 눌러 주세요.';
          });
          return;
        }
      }

      if (_isTitleExtract || _isChapterExtract) {
        try {
          final decoded = jsonDecode(text);
          if (_isTitleExtract && decoded is Map && (decoded['title'] as String?)?.isEmpty == true) {
            if (!mounted) return;
            setState(() {
              _extracting = false;
              _statusMessage = '제목을 찾지 못했습니다. 페이지가 완전히 로드됐는지 확인해 주세요.';
            });
            return;
          }
          if (_isChapterExtract && decoded is Map) {
            final chapters = decoded['chapters'] as List?;
            if (chapters == null || chapters.isEmpty) {
              final popped = await _tryHttpChapterExtract(popOnSuccess: true);
              if (popped) return;
              if (!mounted) return;
              setState(() {
                _extracting = false;
                _statusMessage = '회차 목록을 찾지 못했습니다. 목록이 보일 때까지 기다려 주세요.';
              });
              return;
            }
          }
        } catch (_) {}
      }

      if (!mounted) return;
      Navigator.of(context).pop(text);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _statusMessage = '읽기 실패: $e';
      });
    }
  }

  Future<String?> _readCapturedHtml(InAppWebViewController controller) async {
    try {
      final captured = await controller.evaluateJavascript(
        source:
            'window.__awrCapturedHtml || document.documentElement.innerHTML || ""',
      );
      final text = captured?.toString().trim();
      if (text != null && text.isNotEmpty && text != 'null') {
        return text;
      }
    } catch (_) {}
    return controller.getHtml();
  }

  void _reload() {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      _loading = true;
      _statusMessage = '다시 불러오는 중...';
    });
    controller.reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = _statusMessage ?? widget.hint;

    return Scaffold(
      appBar: AppBar(
        title: Text(_cloudflare ? '사람 확인' : '사이트에서 가져오기'),
        actions: [
          IconButton(
            tooltip: '다시 불러오기',
            onPressed: _controller == null ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StepRail(
                  labels: ['사이트 접속', '사람 확인', '$_targetLabel 가져오기'],
                  current: _step,
                  waitingOnPerson: _cloudflare,
                ),
                const SizedBox(height: 14),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
                if (_host != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _host!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          SizedBox(
            height: 2,
            child: _loading && _showWebView
                ? const LinearProgressIndicator(minHeight: 2)
                : ColoredBox(color: scheme.outlineVariant),
          ),
          Expanded(
            child: Stack(
              children: [
                if (_showWebView)
                  InAppWebView(
                    initialUrlRequest: URLRequest(url: WebUri(_effectiveUrl)),
                    initialSettings:
                        createWebViewSettings(disableContextMenu: false),
                    initialUserScripts: createWebViewUserScripts(),
                    onWebViewCreated: (controller) => _controller = controller,
                    onRenderProcessGone: (controller, detail) {
                      logRenderProcessGone(controller, detail);
                      if (!mounted) return;
                      setState(() {
                        _loading = false;
                        _statusMessage =
                            '브라우저가 종료되었습니다. 새로고침 후 다시 시도해 주세요.';
                      });
                    },
                    onLoadStart: (_, _) {
                      if (!mounted) return;
                      setState(() {
                        _loading = true;
                        _statusMessage = '페이지 로드 중...';
                      });
                    },
                    onLoadStop: (_, url) async {
                      final host = url?.host;
                      if (mounted && host != null && host.isNotEmpty) {
                        setState(() => _host = host);
                      }
                      await _refreshPageState();
                      await _detectPageTotal();
                    },
                    onReceivedError: (_, request, error) {
                      if (!mounted) return;
                      if (shouldIgnoreWebViewError(request, error)) return;
                      setState(() {
                        _loading = false;
                        _statusMessage = '로드 오류: ${error.description}';
                      });
                    },
                  ),
                if (!_showWebView)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '사이트에 접속하는 중',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: _cloudflare ? _waitingBar(theme) : _extractButton(),
            ),
          ),
        ],
      ),
    );
  }

  /// 사람이 확인을 마칠 차례일 때는 누를 수 없는 버튼 대신 안내를 둡니다.
  Widget _waitingBar(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: scheme.tertiary.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.tertiary.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.touch_app_outlined, size: 20, color: scheme.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _canAutoExtract
                  ? '확인을 마치면 자동으로 이어집니다'
                  : '확인을 마치면 가져올 수 있습니다',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: _controller == null ? null : _reload,
            child: const Text('다시 불러오기'),
          ),
        ],
      ),
    );
  }

  Widget _extractButton() {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: _extracting || _loading ? null : _extract,
        icon: _extracting
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.download),
        label: Text(
          _extracting ? '$_targetLabel 가져오는 중' : '$_targetLabel 가져오기',
        ),
      ),
    );
  }
}

/// 접속 → 사람 확인 → 가져오기 중 지금 어디인지 보여 줍니다.
class _StepRail extends StatelessWidget {
  const _StepRail({
    required this.labels,
    required this.current,
    required this.waitingOnPerson,
  });

  final List<String> labels;
  final int current;

  /// 앱이 아니라 사람이 움직일 차례인지. 색으로 구분합니다.
  final bool waitingOnPerson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = waitingOnPerson ? scheme.tertiary : scheme.primary;
    final duration = MediaQuery.of(context).disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    Widget line(bool filled, {required bool visible}) {
      return Expanded(
        child: AnimatedContainer(
          duration: duration,
          height: 2,
          color: !visible
              ? Colors.transparent
              : filled
                  ? scheme.primary
                  : scheme.outlineVariant,
        ),
      );
    }

    return Semantics(
      label: '${labels.length}단계 중 ${current + 1}단계, ${labels[current]}',
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: Column(
                  children: [
                    Row(
                      children: [
                        line(i <= current, visible: i > 0),
                        AnimatedContainer(
                          duration: duration,
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < current
                                ? scheme.primary
                                : i == current
                                    ? active
                                    : Colors.transparent,
                            border: Border.all(
                              width: 2,
                              color: i < current
                                  ? scheme.primary
                                  : i == current
                                      ? active
                                      : scheme.outlineVariant,
                            ),
                          ),
                          child: i < current
                              ? Icon(
                                  Icons.check,
                                  size: 16,
                                  color: scheme.onPrimary,
                                )
                              : Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1,
                                    fontWeight: FontWeight.w700,
                                    color: i == current
                                        ? scheme.onPrimary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                        ),
                        line(i < current, visible: i < labels.length - 1),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      labels[i],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight:
                            i == current ? FontWeight.w700 : FontWeight.w500,
                        color: i == current
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
