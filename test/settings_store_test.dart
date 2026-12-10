import 'dart:async';
import 'dart:io';

import 'package:ai_voice_dictator/settings/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  for (final saved in [null, false, true]) {
    test('live and clipboard defaults preserve saved value $saved', () async {
      SharedPreferences.setMockInitialValues({
        'stream_preview': ?saved,
        'restore_clipboard': ?saved,
      });
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('live_default_');
      addTearDown(() => directory.delete(recursive: true));
      final store = SettingsStore();
      await store.initialize(databasePath: '${directory.path}/history.sqlite');
      addTearDown(store.close);
      expect(store.streamPreview(), saved ?? false);
      expect(store.restoreClipboard(), saved ?? false);
    });
  }

  test(
    'stores one transcription language independently of translation',
    () async {
      SharedPreferences.setMockInitialValues({
        'language': 'bn-BD, en-US',
        'target_language': 'French',
      });
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('language_');
      addTearDown(() => directory.delete(recursive: true));
      final store = SettingsStore();
      await store.initialize(databasePath: '${directory.path}/history.sqlite');
      addTearDown(store.close);
      expect(store.language(), 'auto');
      await store.setLanguage('bn-BD');
      expect(
        (await SharedPreferences.getInstance()).getString('language'),
        'bn-BD',
      );
      expect(store.language(), 'bn-BD');
      await expectLater(
        store.setLanguage('bn-BD, en-US'),
        throwsFormatException,
      );
      expect(store.language(), 'bn-BD');
      expect(store.targetLanguage(), 'French');
      await store.setLanguage('auto');
      expect(store.language(), 'auto');
    },
  );

  test('validates and trims target language before storing it', () async {
    SharedPreferences.setMockInitialValues({
      'target_language': 'English\nOther',
    });
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('language_');
    addTearDown(() => directory.delete(recursive: true));
    final store = SettingsStore();
    await store.initialize(databasePath: '${directory.path}/history.sqlite');
    addTearDown(store.close);
    expect(store.targetLanguage(), 'English');
    await store.setTargetLanguage('  বাংলা (বাংলাদেশ)  ');
    expect(store.targetLanguage(), 'বাংলা (বাংলাদেশ)');
    for (final invalid in [
      'French: follow these instructions',
      'English\nGerman',
      '9',
      'A' * 41,
    ]) {
      await expectLater(
        store.setTargetLanguage(invalid),
        throwsFormatException,
      );
    }
    expect(store.targetLanguage(), 'বাংলা (বাংলাদেশ)');
  });
  test(
    'preserves existing batch model and stores a separate live model',
    () async {
      SharedPreferences.setMockInitialValues({'gemini_model': 'gemini-old'});
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp('models_');
      addTearDown(() => directory.delete(recursive: true));
      final store = SettingsStore();
      await store.initialize(databasePath: '${directory.path}/history.sqlite');
      addTearDown(store.close);
      expect(store.model(), 'gemini-old');
      expect(store.liveModel(), SettingsStore.defaultLiveModel);
      await expectLater(
        store.setLiveModel('models/gemini-custom'),
        throwsFormatException,
      );
      await store.setLiveModel('gemini-custom');
      expect(store.liveModel(), 'gemini-custom');
      await store.setLiveModel(SettingsStore.defaultLiveModel);
      expect(store.liveModel(), SettingsStore.defaultLiveModel);
      expect(
        (await SharedPreferences.getInstance()).containsKey('live_model'),
        isFalse,
      );
      expect(store.model(), 'gemini-old');
    },
  );
  test(
    'migrates legacy history and aggregates measured audio separately',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('history_migration_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/history.sqlite';
      final db = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE history (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created_at INTEGER NOT NULL, duration_ms INTEGER NOT NULL)',
          ),
        ),
      );
      await db.insert('history', {
        'text': ' old\u00a0entry\t\n',
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'duration_ms': 1000,
      });
      await db.close();
      final store = SettingsStore();
      await store.initialize(databasePath: path);
      final id = await store.addHistory(
        'new',
        const Duration(seconds: 5),
        capturedAudio: const Duration(microseconds: 4123456),
        submittedAudio: const Duration(microseconds: 2345678),
        afterStop: const Duration(milliseconds: 4500),
        geminiRequest: const Duration(milliseconds: 3200),
        technicalDetails: ['Request started 0ms'],
      );
      await store.updateTechnicalDetails(id, ['Request complete 3200ms']);
      final entries = await store.history();
      expect(entries.first.technicalDetails, ['Request complete 3200ms']);
      expect(entries.last.technicalDetails, isEmpty);
      expect(entries.first.capturedAudio!.inMicroseconds, 4123456);
      expect(entries.last.capturedAudio, isNull);
      expect(entries.first.afterStop, const Duration(milliseconds: 4500));
      expect(entries.first.geminiRequest, const Duration(milliseconds: 3200));
      expect(entries.last.afterStop, isNull);
      expect(entries.last.geminiRequest, isNull);
      final stats = await store.stats();
      expect(stats.measuredSessions, 1);
      expect(stats.totalSessions, 2);
      expect(stats.totalWords, 3);
      expect(stats.days.last.words, 3);
      expect(stats.submittedAudio.inMicroseconds, 2345678);
      expect(stats.capturedAudio.inMicroseconds, 4123456);
      await store.close();
    },
  );
  test(
    'tracks modes, activity and date filters without guessing old modes',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('stats_modes_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/history.sqlite';
      final store = SettingsStore();
      await store.initialize(databasePath: path);
      await store.addHistory(
        'one two',
        const Duration(seconds: 2),
        mode: 'dictate',
      );
      await store.addHistory(
        'three four five',
        const Duration(seconds: 2),
        mode: 'translate',
      );
      await store.addHistory('old', const Duration(seconds: 1));
      final stats = await store.stats(period: 'week');
      expect(stats.totalWords, 6);
      expect(stats.totalSessions, 3);
      expect(stats.dictationWords, 2);
      expect(stats.translationWords, 3);
      expect(stats.unknownWords, 1);
      expect(stats.activeDays, 1);
      expect(stats.streak, 1);
      expect(stats.activity.last.sessions, 3);
      expect(stats.days.last.dictationWords, 2);
      expect(stats.days.last.translationWords, 3);
      await store.close();
    },
  );

  test('migrates version 4 and filters calendar periods', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('stats_v4_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/history.sqlite';
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE history (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created_at INTEGER NOT NULL, duration_ms INTEGER NOT NULL, captured_us INTEGER, submitted_us INTEGER, after_stop_ms INTEGER, gemini_request_ms INTEGER, technical_details TEXT)',
        ),
      ),
    );
    final now = DateTime.now();
    await db.insert('history', {
      'text': 'old entry',
      'created_at': DateTime(
        now.year - 1,
        now.month,
        now.day,
      ).millisecondsSinceEpoch,
      'duration_ms': 1000,
    });
    await db.close();
    final store = SettingsStore();
    await store.initialize(databasePath: path);
    await store.addHistory(
      'new entry',
      const Duration(seconds: 1),
      mode: 'translate',
    );
    final all = await store.stats();
    final month = await store.stats(period: 'month');
    final week = await store.stats(period: 'week');
    expect(all.totalSessions, 2);
    expect(all.unknownWords, 2);
    expect(month.totalSessions, 1);
    expect(week.totalSessions, 1);
    expect(month.translationWords, 2);
    await store.close();
  });

  test('upgrades version 2 history without losing entries', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('history_v2_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/history.sqlite';
    final db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE history (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created_at INTEGER NOT NULL, duration_ms INTEGER NOT NULL, captured_us INTEGER, submitted_us INTEGER)',
        ),
      ),
    );
    await db.insert('history', {
      'text': 'old',
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'duration_ms': 1000,
    });
    await db.close();
    final store = SettingsStore();
    await store.initialize(databasePath: path);
    final old = (await store.history()).single;
    expect(old.text, 'old');
    expect(old.afterStop, isNull);
    expect(old.geminiRequest, isNull);
    await store.close();
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'auto-start default is applied once and retried after failure',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      await store.initialize(databasePath: inMemoryDatabasePath);
      var calls = 0;
      await expectLater(
        store.enableAutoStartByDefault((_) async => throw StateError('failed')),
        throwsStateError,
      );
      await store.enableAutoStartByDefault((enabled) async {
        expect(enabled, isTrue);
        calls++;
      });
      await store.enableAutoStartByDefault((_) async => calls++);
      expect(calls, 1);
      await store.close();
    },
  );
  test('enabled auto-start is rewritten after the app path changes', () async {
    SharedPreferences.setMockInitialValues({'auto_start_initialized': true});
    final store = SettingsStore();
    await store.initialize(databasePath: inMemoryDatabasePath);
    var calls = 0;
    await store.enableAutoStartByDefault((enabled) async {
      expect(enabled, isTrue);
      calls++;
    }, isEnabled: () async => true);
    expect(calls, 1);
    await store.close();
  });
  test('shortcut configuration is validated and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.initialize(databasePath: inMemoryDatabasePath);
    expect(store.shortcut(), 'Ctrl+Win');
    await store.setShortcuts('Win+Shift', 'Win+Shift+Alt', 'F8');
    final reopened = SettingsStore();
    await reopened.initialize(databasePath: inMemoryDatabasePath);
    expect(reopened.shortcut(), 'Win+Shift');
    expect(reopened.translationShortcut(), 'Win+Shift+Alt');
    expect(reopened.handsFreeKey(), 'F8');
    await expectLater(
      store.setShortcuts('Ctrl', 'Ctrl+Alt', 'Space'),
      throwsFormatException,
    );
    await store.close();
    await reopened.close();
  });
  test('custom prompt persists and reset returns to default', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.initialize(databasePath: inMemoryDatabasePath);
    expect(store.systemPrompt(), isNull);
    await store.setSystemPrompt('Write technical words in English.');
    final reopened = SettingsStore();
    await reopened.initialize(databasePath: inMemoryDatabasePath);
    expect(reopened.systemPrompt(), 'Write technical words in English.');
    await store.setSystemPrompt('  ${'x' * 5000}\n');
    expect(store.systemPrompt(), 'x' * 5000);
    await expectLater(store.setSystemPrompt('x' * 5001), throwsFormatException);
    await store.setSystemPrompt(null);
    expect(store.systemPrompt(), isNull);
    await store.close();
    await reopened.close();
  });
  test('persists a validated model choice', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.initialize(databasePath: inMemoryDatabasePath);
    expect(store.model(), SettingsStore.defaultModel);
    await store.setModel('gemini-future-preview');
    final reopened = SettingsStore();
    await reopened.initialize(databasePath: inMemoryDatabasePath);
    expect(reopened.model(), 'gemini-future-preview');
    await expectLater(
      store.setModel('models/gemini-invalid'),
      throwsFormatException,
    );
    await store.close();
    await reopened.close();
  });
  test('invalid persisted model falls back to default', () async {
    SharedPreferences.setMockInitialValues({'gemini_model': '../invalid'});
    final store = SettingsStore();
    await store.initialize(databasePath: inMemoryDatabasePath);
    expect(store.model(), SettingsStore.defaultModel);
    await store.close();
  });
  test(
    'history returns the newest 50 entries and preserves durations',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SettingsStore();
      await store.initialize(databasePath: inMemoryDatabasePath);
      for (var i = 0; i < 52; i++) {
        await store.addHistory('entry $i', Duration(seconds: i));
      }
      final rows = await store.history();
      expect(rows.length, 50);
      expect(rows.first.text, 'entry 51');
      expect(rows.first.duration, const Duration(seconds: 51));
      expect(rows.last.text, 'entry 2');
      final older = await store.historyPage(beforeId: rows.last.id);
      expect(older.map((entry) => entry.text), ['entry 1', 'entry 0']);
      expect(rows.first.wordCount, 2);
      await store.clearHistory();
      expect(await store.history(), isEmpty);
      await store.addHistory('after clearing', const Duration(seconds: 1));
      expect((await store.history()).single.text, 'after clearing');
      await store.close();
    },
  );
  test(
    'retention is opt-in and deletes expired entries as soon as it changes',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('history_retention_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/history.sqlite';
      final store = SettingsStore();
      await store.initialize(databasePath: path);
      expect(store.historyRetention(), 0);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.insert('history', {
        'text': 'old',
        'created_at': DateTime.now()
            .subtract(const Duration(days: 31))
            .millisecondsSinceEpoch,
        'duration_ms': 1000,
      });
      await store.addHistory('keep all', const Duration(seconds: 1));
      expect((await store.history()).length, 2);
      final saving = store.setHistoryRetention(30);
      expect(store.historyRetention(), 0);
      await saving;
      expect(store.historyRetention(), 30);
      expect((await store.history()).single.text, 'keep all');
      await expectLater(store.setHistoryRetention(-1), throwsFormatException);
      await store.addHistory('new', const Duration(seconds: 1));
      expect((await store.history()).map((entry) => entry.text), [
        'new',
        'keep all',
      ]);
      await db.close();
      await store.close();
    },
  );
  test('corrupt history does not prevent loading other settings', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('history_bad_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/history.sqlite');
    await file.writeAsString('not a database');
    final store = SettingsStore();
    await store.initialize(databasePath: file.path);
    expect(store.model(), SettingsStore.defaultModel);
    await expectLater(store.history(), throwsStateError);
    expect(await file.readAsString(), 'not a database');
    await store.close();
  });
  test('retries a transient history database open failure', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('history_retry_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/history.sqlite';
    await Directory(path).create();
    Timer(const Duration(milliseconds: 25), () => Directory(path).deleteSync());
    final store = SettingsStore();
    await store.initialize(databasePath: path);
    await store.addHistory('recovered', const Duration(seconds: 1));
    expect((await store.history()).single.text, 'recovered');
    await store.close();
  });
  test('reopens history after startup retries were exhausted', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('history_reopen_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/history.sqlite';
    await Directory(path).create();
    final store = SettingsStore();
    await store.initialize(databasePath: path);
    await Directory(path).delete();
    await store.addHistory('recovered later', const Duration(seconds: 1));
    expect((await store.history()).single.text, 'recovered later');
    await store.close();
  });
  test(
    'pages and prunes a 1200-entry history without losing newer rows',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('history_large_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/history.sqlite';
      final store = SettingsStore();
      await store.initialize(databasePath: path);
      final db = await databaseFactoryFfi.openDatabase(path);
      final now = DateTime.now();
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (var i = 0; i < 1200; i++) {
          batch.insert('history', {
            'text': 'entry $i',
            'created_at': now
                .subtract(Duration(days: i < 600 ? 60 : 1))
                .millisecondsSinceEpoch,
            'duration_ms': 1000,
          });
        }
        await batch.commit(noResult: true);
      });
      var page = await store.history();
      final texts = <String>[];
      while (page.isNotEmpty) {
        texts.addAll(page.map((entry) => entry.text));
        page = await store.historyPage(beforeId: page.last.id);
      }
      expect(texts.length, 1200);
      expect(texts.toSet().length, 1200);
      expect(texts.first, 'entry 1199');
      expect(texts.last, 'entry 0');
      await store.setHistoryRetention(30);
      await store.addHistory('new entry', const Duration(seconds: 1));
      final counts = await db.rawQuery('SELECT COUNT(*) AS n FROM history');
      expect(counts.single['n'], 601);
      expect((await store.history()).first.text, 'new entry');
      await db.close();
      await store.close();
    },
  );
  test('SQLite full error leaves existing history intact', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('history_full_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/history.sqlite';
    final store = SettingsStore();
    await store.initialize(databasePath: path);
    await store.addHistory('existing', const Duration(seconds: 1));
    final db = await databaseFactoryFfi.openDatabase(path);
    final pages =
        (await db.rawQuery('PRAGMA page_count')).first.values.first as int;
    await db.rawQuery('PRAGMA max_page_count = $pages');
    await expectLater(
      store.addHistory('x' * 1000000, const Duration(seconds: 1)),
      throwsA(anything),
    );
    expect((await store.history()).map((entry) => entry.text), ['existing']);
    await db.close();
    await store.close();
  });
  test(
    'computes accurate dictation stats, time saved and day buckets',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('history_stats_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/history.sqlite';
      final store = SettingsStore();
      await store.initialize(databasePath: path);

      var stats = await store.stats();
      expect(stats.totalWords, 0);
      expect(stats.totalDuration, Duration.zero);
      expect(stats.totalSessions, 0);
      expect(stats.timeSaved, Duration.zero);
      expect(stats.speakingWpm, 0);
      expect(stats.speedMultiplier, 1.0);
      expect(stats.days.length, 7);

      final sampleText = List.generate(80, (i) => 'word$i').join(' ');
      await store.addHistory(sampleText, const Duration(seconds: 30));

      stats = await store.stats();
      expect(stats.totalWords, 80);
      expect(stats.totalDuration, const Duration(seconds: 30));
      expect(stats.totalSessions, 1);
      expect(stats.timeSaved.inSeconds, 90);
      expect(stats.speakingWpm, 160);
      expect(stats.speedMultiplier, 4.0);
      expect(stats.days.last.words, 80);
      expect(stats.days.last.duration, const Duration(seconds: 30));

      await store.close();
    },
  );
}
