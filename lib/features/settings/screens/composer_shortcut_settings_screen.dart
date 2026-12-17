import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../providers/app_providers.dart';
import '../../agent/widgets/caps_page_chrome.dart';

class ComposerShortcutSettingsScreen extends ConsumerStatefulWidget {
  const ComposerShortcutSettingsScreen({super.key});

  @override
  ConsumerState<ComposerShortcutSettingsScreen> createState() =>
      _ComposerShortcutSettingsScreenState();
}

class _ComposerShortcutSettingsScreenState
    extends ConsumerState<ComposerShortcutSettingsScreen> {
  bool _saving = false;

  Future<void> _set(ComposerShortcut item, bool visible) async {
    if (_saving) return;
    setState(() => _saving = true);
    final current = ref.read(composerShortcutsProvider);
    final next = {...current};
    if (visible) {
      next.add(item);
    } else {
      next.remove(item);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setStringList(kComposerShortcutsPrefKey, [
        for (final entry in ComposerShortcut.values)
          if (next.contains(entry)) entry.name,
      ])) {
        throw StateError('shortcut settings not saved');
      }
      if (mounted) ref.read(composerShortcutsProvider.notifier).state = next;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未能保存底部胶囊设置，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = ref.watch(composerShortcutsProvider);
    return Scaffold(
      appBar: const CapsPageHeader(title: '底部胶囊'),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
          children: [
            const ListTile(subtitle: Text('只在有内容时显示。放不下时可左右滑动。')),
            for (final item in ComposerShortcut.values)
              SwitchListTile.adaptive(
                title: Text(item.label),
                value: visible.contains(item),
                onChanged: _saving ? null : (enabled) => _set(item, enabled),
              ),
          ],
        ),
      ),
    );
  }
}
