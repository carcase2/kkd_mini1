import 'package:flutter_test/flutter_test.dart';
import 'package:webtoon_reader/services/webview_scripts.dart';

void main() {
  group('isCloudflareHtml', () {
    test('사람 확인 화면을 알아본다', () {
      const html = '<html><head><title>Just a moment...</title></head>'
          '<body><script>window._cf_chl_opt={cvId:"3"};</script>'
          '<script src="/cdn-cgi/challenge-platform/h/g/orchestrate/chl_page/v1">'
          '</script></body></html>';
      expect(WebViewScripts.isCloudflareHtml(html), isTrue);
    });

    test('제목이 번역돼도 확인 화면을 알아본다', () {
      const html = '<title>잠시만 기다리십시오…</title>'
          '<script src="/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1">'
          '</script>';
      expect(WebViewScripts.isCloudflareHtml(html), isTrue);
    });

    test('감시 스크립트만 있는 정상 페이지는 확인 화면이 아니다', () {
      const html = '<html><body><div class="catalog">목록</div>'
          '<script>a.src="/cdn-cgi/challenge-platform/scripts/jsd/main.js";'
          '</script>'
          '<script src="/cdn-cgi/challenge-platform/h/g/scripts/jsd/abc/main.js">'
          '</script></body></html>';
      expect(WebViewScripts.isCloudflareHtml(html), isFalse);
    });

    test('회차 목록이 있으면 확인 화면이 아니다', () {
      const html = '<a class="ep-row-v2-link" href="/webtoon/x/1">1화</a>'
          '<script src="/cdn-cgi/challenge-platform/h/g/orchestrate/x"></script>';
      expect(WebViewScripts.isCloudflareHtml(html), isFalse);
    });

    test('빈 값은 확인 화면이 아니다', () {
      expect(WebViewScripts.isCloudflareHtml(null), isFalse);
      expect(WebViewScripts.isCloudflareHtml(''), isFalse);
    });
  });
}
