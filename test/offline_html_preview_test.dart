import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/files/services/offline_html_preview.dart';

void main() {
  group('isHtmlPreviewPath', () {
    test('识别 .html / .htm 且忽略大小写与目录字面量', () {
      expect(isHtmlPreviewPath('/a/report.html'), isTrue);
      expect(isHtmlPreviewPath(r'C:\a\Report.HTM'), isTrue);
      expect(isHtmlPreviewPath('report.HtMl'), isTrue);
      expect(isHtmlPreviewPath('/a/report.md'), isFalse);
      expect(isHtmlPreviewPath('/a/html'), isFalse);
      expect(isHtmlPreviewPath('/a/.html'), isFalse);
      expect(isHtmlPreviewPath(''), isFalse);
    });
  });

  group('buildOfflineHtmlDocument', () {
    test('CSP 紧跟 head 开标签', () {
      const source =
          '<!doctype html><html><head><title>x</title></head>'
          '<body><h1>Hi</h1></body></html>';
      final out = buildOfflineHtmlDocument(source);
      expect(out, contains('<head>$offlineHtmlCspMeta<title>'));
      expect(out.endsWith('<body><h1>Hi</h1></body></html>'), isTrue);
    });

    test('无 head 时在 html 后补 head', () {
      final out = buildOfflineHtmlDocument('<html lang="zh"><body>正文</body>');
      expect(
        out,
        '<html lang="zh"><head>$offlineHtmlCspMeta</head><body>正文</body>',
      );
    });

    test('片段直接前置 CSP', () {
      expect(
        buildOfflineHtmlDocument('<p>x</p>'),
        '$offlineHtmlCspMeta<p>x</p>',
      );
    });
  });

  group('isAllowedOfflineHtmlNavigation', () {
    test('只放行 about:blank 与页内锚点', () {
      expect(isAllowedOfflineHtmlNavigation('about:blank'), isTrue);
      expect(isAllowedOfflineHtmlNavigation('about:blank#toc-1'), isTrue);
      expect(isAllowedOfflineHtmlNavigation('https://example.com'), isFalse);
      expect(isAllowedOfflineHtmlNavigation('file:///etc/passwd'), isFalse);
      expect(isAllowedOfflineHtmlNavigation('about:blank?x=1'), isFalse);
    });
  });

  group('loadOfflineHtmlPreview', () {
    test('stat + readFileRange 分块读取完整内容并校验大小', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(previewChunkBytes + 5, (i) => 97 + (i % 26)),
      );
      var statCalls = 0;
      final chunks = <String>[];
      final result = await loadOfflineHtmlPreview(
        remotePath: '/w/report.html',
        isActive: () => true,
        call: (method, args) async {
          if (method == 'stat') {
            statCalls++;
            return {'size': bytes.length};
          }
          if (method == 'readFileRange') {
            chunks.add(method);
            final offset = args['offset'] as int;
            final length = args['length'] as int;
            return Uint8List.sublistView(
              bytes,
              offset,
              (offset + length).clamp(0, bytes.length),
            );
          }
          fail('unexpected call $method');
        },
      );
      expect(result.length, bytes.length);
      expect(statCalls, 2);
      expect(chunks, hasLength(2));
    });

    test('空文件直接报错, 不降级到 readTextFile', () async {
      var legacyCalled = false;
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/empty.html',
          isActive: () => true,
          call: (method, args) async {
            if (method == 'stat') return {'size': 0};
            legacyCalled = true;
            return {'content': ''};
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewEmptyMessage,
          ),
        ),
      );
      expect(legacyCalled, isFalse);
    });

    test('超过 32 MB 报错且不开始分块读取', () async {
      var rangeCalled = false;
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/big.html',
          isActive: () => true,
          call: (method, args) async {
            if (method == 'stat') return {'size': previewMaxBinaryBytes + 1};
            rangeCalled = true;
            return Uint8List(0);
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewOversizeMessage,
          ),
        ),
      );
      expect(rangeCalled, isFalse);
    });

    test('读取后大小变化报错', () async {
      var statCalls = 0;
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/report.html',
          isActive: () => true,
          call: (method, args) async {
            if (method == 'stat') {
              statCalls++;
              return {'size': statCalls == 1 ? 4 : 5};
            }
            return Uint8List.fromList([60, 104, 62, 120]);
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewChangedMessage,
          ),
        ),
      );
    });

    test('老桌面端不支持 stat 时, 未截断的 readTextFile 可兜底', () async {
      final result = await loadOfflineHtmlPreview(
        remotePath: '/w/report.html',
        isActive: () => true,
        call: (method, args) async {
          if (method == 'stat') throw Exception('method not found');
          return {'content': '<h1>ok</h1>', 'truncated': false};
        },
      );
      expect(result, '<h1>ok</h1>');
    });

    test('readTextFile 明确截断时报不完整错误', () async {
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/report.html',
          isActive: () => true,
          call: (method, args) async {
            if (method == 'stat') throw Exception('method not found');
            return {'content': '<html>', 'truncated': true};
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewIncompleteMessage,
          ),
        ),
      );
    });

    test('分块中途返回空块时报不完整数据', () async {
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/report.html',
          isActive: () => true,
          call: (method, args) async {
            if (method == 'stat') return {'size': 10};
            if (method == 'readFileRange') return Uint8List(0);
            return {'content': '<html>', 'truncated': true};
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewIncompleteMessage,
          ),
        ),
      );
    });

    test('取消后停止且不降级', () async {
      var active = true;
      await expectLater(
        loadOfflineHtmlPreview(
          remotePath: '/w/report.html',
          isActive: () => active,
          call: (method, args) async {
            active = false;
            return {'size': 10};
          },
        ),
        throwsA(
          isA<OfflineHtmlPreviewException>().having(
            (e) => e.message,
            'message',
            htmlPreviewCancelledMessage,
          ),
        ),
      );
    });
  });
}
