part of 'app_store.dart';

extension EditorImages on AppStore {
  /// Android can destroy the activity while its camera app is in front. The
  /// draft key lets a returned photo go back to the correct card, not a new one.
  Future<void> recoverCameraDraft({
    bool hasPreloadedKey = false,
    String? preloadedKey,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final key = hasPreloadedKey ? preloadedKey : await setting('cameraDraft');
    if (key == null) return;
    try {
      final result = await ImagePicker().retrieveLostData();
      if (result.exception != null) throw result.exception!;
      final draft = await setting(key);
      if (draft != null && result.files?.isNotEmpty == true) {
        final data = decodeObject(draft);
        var source = data['source'] as String;
        var cursor = (data['cursor'] as int? ?? source.length).clamp(
          0,
          source.length,
        );
        final mediaFiles = [
          for (final file in result.files!)
            (id: newId(), name: file.name, bytes: await file.readAsBytes()),
        ];
        await db.transaction(() async {
          for (final file in mediaFiles) {
            await db.customStatement(
              'INSERT OR REPLACE INTO media VALUES (?,?,?)',
              [file.id, file.name, file.bytes],
            );
            final text = '\n${formatImageMarkup(file.id)}\n';
            source = source.replaceRange(cursor, cursor, text);
            cursor += text.length;
          }
          await setSetting(
            key,
            jsonEncode({...data, 'source': source, 'cursor': cursor}),
          );
          await clearSetting('cameraDraft');
        });
        for (final file in mediaFiles) {
          _cacheMedia(file.id, file.bytes);
        }
        if (mediaFiles.isNotEmpty) mediaRevision.value++;
        changed();
      } else {
        await clearSetting('cameraDraft');
      }
    } catch (error, stack) {
      // Keep the draft and marker if recovery failed, rather than losing a shot.
      DiagnosticLog.instance.error('恢复拍照草稿', error, stack);
    }
  }
}
