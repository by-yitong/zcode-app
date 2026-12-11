import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/features/chat/screens/file_preview_screen.dart';

/// 文件预览页路径解析纯函数单测 (任务卡: AI 消息文件链接 → 可点击预览)
void main() {
  group('parseFileLinkTarget', () {
    test('file:// URI → 去掉 scheme 得本地路径', () {
      final t = parseFileLinkTarget('file:///a/b.dart');
      expect(t.path, '/a/b.dart');
      expect(t.line, isNull);
    });

    test('file:// URI 带行号尾缀 → 剥离并解析行号', () {
      final t = parseFileLinkTarget('file:///a/b.dart:7');
      expect(t.path, '/a/b.dart');
      expect(t.line, 7);
    });

    test('绝对路径 + 尾缀 :42 → path 剥离行号', () {
      final t = parseFileLinkTarget('/a/b.dart:42');
      expect(t.path, '/a/b.dart');
      expect(t.line, 42);
    });

    test('相对路径 + workspace 拼接', () {
      final t = parseFileLinkTarget('lib/x.dart', workspace: '/home/w');
      expect(t.path, '/home/w/lib/x.dart');
      expect(t.line, isNull);
    });

    test('相对路径 ./ 前缀剥离后拼接', () {
      final t = parseFileLinkTarget('./lib/x.dart', workspace: '/home/w');
      expect(t.path, '/home/w/lib/x.dart');
    });

    test('无扩展名路径原样保留', () {
      final t = parseFileLinkTarget('/a/b');
      expect(t.path, '/a/b');
      expect(t.line, isNull);
    });

    test('无扩展名路径 + 行号尾缀', () {
      final t = parseFileLinkTarget('/a/b:3');
      expect(t.path, '/a/b');
      expect(t.line, 3);
    });

    test('非数字尾缀不算行号 (保留在路径中)', () {
      final t = parseFileLinkTarget('/a/b.dart:x');
      expect(t.path, '/a/b.dart:x');
      expect(t.line, isNull);
    });

    test('无 workspace 时相对路径原样返回', () {
      final t = parseFileLinkTarget('lib/x.dart');
      expect(t.path, 'lib/x.dart');
      expect(t.line, isNull);
    });

    test('Windows 绝对路径不拼 workspace (真机三层嵌套回归)', () {
      const ws = r'C:\Users\admin\.zcode\workspace\draft-1';
      const abs = r'C:\Users\admin\.zcode\workspace\draft-1\handoff\a.txt';
      final t = parseFileLinkTarget(abs, workspace: ws);
      expect(t.path, abs);
      // 调用方与预览页各解析一次也幂等
      final t2 = parseFileLinkTarget(t.path, workspace: ws);
      expect(t2.path, abs);
    });

    test('Windows 相对路径用反斜杠拼接', () {
      final t = parseFileLinkTarget(
        'handoff/a.txt',
        workspace: r'C:\Users\admin\ws',
      );
      expect(t.path, r'C:\Users\admin\ws\handoff\a.txt');
    });

    test('已带 workspace 前缀不重复拼', () {
      final t = parseFileLinkTarget('/home/w/lib/x.dart', workspace: '/home/w');
      expect(t.path, '/home/w/lib/x.dart');
      final t2 = parseFileLinkTarget('lib/x.dart', workspace: '/home/w');
      final t3 = parseFileLinkTarget(t2.path, workspace: '/home/w');
      expect(t3.path, '/home/w/lib/x.dart');
    });

    test('Windows 路径行号尾缀', () {
      final t = parseFileLinkTarget(r'C:\a\b.dart:42');
      expect(t.path, r'C:\a\b.dart');
      expect(t.line, 42);
    });

    test('file:///C:/ 盘符形态', () {
      final t = parseFileLinkTarget('file:///C:/a/b.txt');
      expect(t.path, 'C:/a/b.txt');
    });

    test('前后空白与首尾 trim', () {
      final t = parseFileLinkTarget('  /a/b.dart  ');
      expect(t.path, '/a/b.dart');
    });
  });

  group('filePreviewRouteUrl', () {
    test('query 参数正确 encode, line 仅在有值时输出', () {
      expect(
        filePreviewRouteUrl('/a/b.dart'),
        '/file-preview?path=%2Fa%2Fb.dart',
      );
      expect(
        filePreviewRouteUrl('/a/b.dart', workspace: '/home/w', line: 42),
        '/file-preview?path=%2Fa%2Fb.dart&workspace=%2Fhome%2Fw&line=42',
      );
    });
  });

  group('codeLangOf (代码高亮语言映射)', () {
    test('常见扩展名', () {
      expect(codeLangOf('/a/b.dart'), 'dart');
      expect(codeLangOf('/a/b.py'), 'python');
      expect(codeLangOf('/a/b.ts'), 'typescript');
      expect(codeLangOf('/a/b.go'), 'go');
      expect(codeLangOf('/a/b.rs'), 'rust');
      expect(codeLangOf('/a/b.yaml'), 'yaml');
      expect(codeLangOf('/a/b.yml'), 'yaml');
      expect(codeLangOf('/a/b.json'), 'json');
      expect(codeLangOf('/a/b.md'), 'markdown');
      expect(codeLangOf('/a/b.sh'), 'bash');
    });

    test('文件名直配 (无扩展名或全名)', () {
      expect(codeLangOf('/x/Dockerfile'), 'dockerfile');
      expect(codeLangOf('/x/.gitignore'), 'bash');
      expect(codeLangOf('/x/pubspec.yaml'), 'yaml');
    });

    test('大写扩展名与未知返回', () {
      expect(codeLangOf('/a/B.DART'), 'dart');
      expect(codeLangOf('/a/b.xyzunknown'), isNull);
      expect(codeLangOf('/a/noext'), isNull);
    });
  });
}
