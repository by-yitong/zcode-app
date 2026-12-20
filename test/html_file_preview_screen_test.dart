import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/core/relay/rpc_codec.dart';
import 'package:zcode_app/features/chat/screens/file_preview_screen.dart';
import 'package:zcode_app/features/files/services/offline_html_preview.dart';
import 'package:zcode_app/providers/app_providers.dart';

class _FileRelay extends Fake implements RelayClient {
  _FileRelay(this.handler);

  final Future<Object?> Function(String method, Map<String, Object?> args)
  handler;
  final calls = <String>[];

  @override
  Future<RpcFrame> rpcCall(String channel, String method, dynamic args) async {
    calls.add('$channel.$method');
    final map = Map<String, Object?>.from(
      (args as List).first as Map<String, dynamic>,
    );
    final body = await handler(method, map);
    return RpcFrame(typeCode: RpcCodec.typeOk, body: body);
  }
}

void main() {
  testWidgets('HTML 默认离线渲染，查看源码仍按需读取原文', (tester) async {
    final bytes = Uint8List.fromList(
      utf8.encode(
        '<!doctype html><html><head></head><body><h1>报告</h1></body></html>',
      ),
    );
    final relay = _FileRelay((method, args) async {
      switch (method) {
        case 'stat':
          return {'size': bytes.length};
        case 'readFileRange':
          final offset = args['offset'] as int;
          final length = args['length'] as int;
          return Uint8List.sublistView(
            bytes,
            offset,
            (offset + length).clamp(0, bytes.length),
          );
        case 'readTextFile':
          return {'content': '<h1>源码内容</h1>', 'truncated': false};
        default:
          fail('unexpected method $method');
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [relayClientProvider.overrideWithValue(relay)],
        child: const MaterialApp(
          home: FilePreviewScreen(path: '/w/report.html'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('查看源码'), findsOneWidget);
    expect(find.text('无法预览网页'), findsNothing);
    expect(relay.calls, ['file.stat', 'file.readFileRange', 'file.stat']);

    await tester.tap(find.byTooltip('查看源码'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('预览网页'), findsOneWidget);
    expect(relay.calls.last, 'file.readTextFile');
    expect(find.textContaining('源码内容', findRichText: true), findsOneWidget);
  });

  testWidgets('HTML 不完整时报错，且仍可切到源码查看已读内容', (tester) async {
    var rangeCalls = 0;
    final relay = _FileRelay((method, args) async {
      switch (method) {
        case 'stat':
          return {'size': 10};
        case 'readFileRange':
          rangeCalls++;
          return rangeCalls == 1
              ? Uint8List.fromList([60, 104, 116, 109])
              : Uint8List(0);
        case 'readTextFile':
          return {
            'content': '<html><body>部分内容</body></html>',
            'truncated': true,
          };
        default:
          fail('unexpected method $method');
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [relayClientProvider.overrideWithValue(relay)],
        child: const MaterialApp(
          home: FilePreviewScreen(path: '/w/partial.html'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法预览网页'), findsOneWidget);
    expect(find.text(htmlPreviewIncompleteMessage), findsOneWidget);

    await tester.tap(find.byTooltip('查看源码'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('预览网页'), findsOneWidget);
    expect(find.text('文件过大，仅显示前 256KB'), findsOneWidget);
    expect(find.textContaining('部分内容', findRichText: true), findsWidgets);
  });

  testWidgets('带行号的 HTML 链接保留源码定位', (tester) async {
    final relay = _FileRelay((method, args) async {
      if (method == 'readTextFile') {
        return {'content': '<h1>源码</h1>', 'truncated': false};
      }
      fail('unexpected method $method');
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [relayClientProvider.overrideWithValue(relay)],
        child: const MaterialApp(
          home: FilePreviewScreen(path: '/w/report.html', line: 2),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(relay.calls, ['file.readTextFile']);
    expect(find.byTooltip('预览网页'), findsOneWidget);
  });
}
