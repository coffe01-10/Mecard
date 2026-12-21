import 'package:flutter/material.dart';

import '../content/speech.dart';
import '../data/app_store.dart';
import 'glass/adaptive_controls.dart';
import 'glass/liquid_glass.dart';
import 'glass/navigation_dock.dart';
import 'glass/popup.dart';
import 'speech_controller.dart';

/// 仅在卡片带有语音时显示，设置沿用现有玻璃菜单。
class CardMediaBar extends StatelessWidget {
  const CardMediaBar({
    super.key,
    required this.store,
    required this.hasSpeech,
    required this.onSettingsChanged,
  });
  final AppStore store;
  final bool hasSpeech;
  final VoidCallback onSettingsChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final p = store.preferences;
      final glass = LiquidGlassScope.of(context);
      final control = _SpeechSurface(
        pill: true,
        child: CommonPopupBox(
          targetBuilder: (open) => TextButton.icon(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            ).merge(glass ? ElasticPress.buttonStyle : null),
            onPressed: open,
            icon: const Icon(Icons.volume_up_outlined, size: 19),
            label: Text('语音 · ${cardAutoplayLabel(p.audioAutoplay)}'),
          ),
          menuListenable: store,
          popupBuilder: (context) => CommonPopupMenu(
            items: [
              CommonPopupMenuItem(
                label: '自动播放 · ${cardAutoplayLabel(p.audioAutoplay)}',
                subItems: [
                  for (final mode in ['off', 'question', 'answer', 'both'])
                    CommonPopupMenuItem(
                      label: cardAutoplayLabel(mode),
                      checked: p.audioAutoplay == mode,
                      onPressed: () =>
                          _save(context, () => p.audioAutoplay = mode),
                    ),
                ],
              ),
              if (hasSpeech) ...[
                CommonPopupMenuItem(
                  label:
                      '朗读语言 · ${p.speechLanguage == 'auto' ? '跟随卡片' : speechLanguageLabel(p.speechLanguage)}',
                  subItems: [
                    for (final language in [
                      'auto',
                      'zh-CN',
                      'en-US',
                      'en-GB',
                      'ja-JP',
                      'ko-KR',
                      'fr-FR',
                      'de-DE',
                      'es-ES',
                    ])
                      CommonPopupMenuItem(
                        label: language == 'auto'
                            ? '跟随卡片'
                            : speechLanguageLabel(language),
                        checked: p.speechLanguage == language,
                        onPressed: () =>
                            _save(context, () => p.speechLanguage = language),
                      ),
                  ],
                ),
                CommonPopupMenuItem(
                  label: '朗读语速 · ${speechRateLabel(p.speechRate)}',
                  subItems: [
                    for (final rate in [.75, 1.0, 1.25, 1.5])
                      CommonPopupMenuItem(
                        label: speechRateLabel(rate),
                        checked: p.speechRate == rate,
                        onPressed: () =>
                            _save(context, () => p.speechRate = rate),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: glass
              ? ElasticButton(
                  enabled: !MediaQuery.disableAnimationsOf(context),
                  child: control,
                )
              : control,
        ),
      );
    },
  );

  Future<void> _save(BuildContext context, VoidCallback update) async {
    onSettingsChanged();
    store.updatePreferences((_) => update());
    try {
      await store.savePreferences();
    } catch (_) {
      if (context.mounted) {
        if (LiquidGlassScope.modernOf(context)) {
          showGlassNotice(context, '语音设置未能保存，请重试');
          return;
        }
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: const Text('语音设置未能保存，请重试'),
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              20 + MediaQuery.paddingOf(context).bottom,
            ),
          ),
        );
      }
    }
  }
}

class CardSpeechClip extends StatelessWidget {
  const CardSpeechClip({
    super.key,
    required this.owner,
    required this.target,
    required this.utterance,
    required this.interactive,
    this.onPlay,
  });
  final Object owner;
  final String target;
  final SpeechUtterance utterance;
  final bool interactive;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final speech = CardSpeechController.instance;
    return ListenableBuilder(
      listenable: speech,
      builder: (context, _) {
        final active = speech.owner == owner && speech.target == target;
        final playing = active && (speech.speaking || speech.loading);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _SpeechSurface(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 16, 4),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: playing ? '停止朗读' : '播放朗读',
                        onPressed: interactive
                            ? onPlay ??
                                  () => speech.toggle(owner, target, utterance)
                            : null,
                        icon: Icon(
                          playing
                              ? Icons.stop_rounded
                              : Icons.volume_up_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              playing ? '正在朗读' : '语音朗读',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${speechLanguageLabel(utterance.language)} · ${speechRateLabel(utterance.rate)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (active && speech.error != null) _SpeechError(speech.error!),
            ],
          ),
        );
      },
    );
  }
}

class _SpeechSurface extends StatelessWidget {
  const _SpeechSurface({required this.child, this.pill = false});
  final Widget child;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final glass = LiquidGlassScope.of(context);
    final ShapeBorder shape = pill
        ? const StadiumBorder()
        : RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(24));
    final material = Material(
      color: glass
          ? Colors.transparent
          : Theme.of(context).colorScheme.surfaceContainerLow,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
    return glass
        ? LiquidGlass(
            style: LiquidGlassScope.controlStyleOf(context),
            borderRadius: pill ? null : BorderRadius.circular(24),
            child: material,
          )
        : material;
  }
}

class _SpeechError extends StatelessWidget {
  const _SpeechError(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
    child: Text(
      message,
      style: TextStyle(
        fontSize: 12,
        height: 1.5,
        color: Theme.of(context).colorScheme.error,
      ),
    ),
  );
}
