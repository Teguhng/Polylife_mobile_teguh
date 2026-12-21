import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mobile_ver/core/theme/app_theme.dart';
import 'package:mobile_ver/core/theme/app_theme_tokens.dart';
import 'package:mobile_ver/core/widgets/poly_markdown_view.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:mobile_ver/features/auth/providers/auth_provider.dart';
import 'package:mobile_ver/features/catatan/models/catatan_model.dart';
import 'package:mobile_ver/features/catatan/providers/catatan_provider.dart';
import 'package:mobile_ver/features/catatan/views/catatan_form_screen.dart';
import 'package:mobile_ver/features/catatan/views/catatan_list_screen.dart';
import 'package:mobile_ver/features/catatan/widgets/catatan_note_card.dart';

class _FakeCatatanNotifier extends CatatanNotifier {
  _FakeCatatanNotifier(List<Catatan> initial) : super(userId: 0) {
    state = AsyncValue.data(List<Catatan>.from(initial));
  }

  final List<({String judul, String isi, String tanggal, bool showPreview})>
  createdCalls = [];
  final List<
    ({int id, String judul, String isi, String tanggal, bool showPreview})
  >
  updatedCalls = [];
  final List<int> deletedIds = [];
  final List<int> restoreIds = [];
  final List<int> purgedIds = [];
  Completer<bool>? pendingRestoreCompleter;
  Completer<CatatanPurgeResult>? pendingPurgeCompleter;

  @override
  Future<bool> fetchCatatan({bool showLoader = true}) async => true;

  @override
  Future<Catatan?> fetchCatatanDetail(int id) async {
    final rows = state.valueOrNull ?? const <Catatan>[];
    for (final row in rows) {
      if (row.id == id) {
        return row;
      }
    }
    return null;
  }

  @override
  Future<bool> createCatatan(
    String judul,
    String isi,
    String tanggal,
    bool showPreview,
  ) async {
    createdCalls.add((
      judul: judul,
      isi: isi,
      tanggal: tanggal,
      showPreview: showPreview,
    ));
    final current = state.valueOrNull ?? const <Catatan>[];
    final nextId = current.isEmpty
        ? 1
        : current.map((e) => e.id).reduce((a, b) => a > b ? a : b) + 1;
    state = AsyncValue.data([
      Catatan(
        id: nextId,
        judul: judul,
        isi: isi,
        previewIsi: showPreview ? isi : '',
        showPreview: showPreview,
        hasFullIsi: true,
        tanggal: tanggal,
        statusSampah: false,
      ),
      ...current,
    ]);
    return true;
  }

  @override
  Future<bool> updateCatatan(
    int id,
    String judul,
    String isi,
    String tanggal,
    bool showPreview,
  ) async {
    updatedCalls.add((
      id: id,
      judul: judul,
      isi: isi,
      tanggal: tanggal,
      showPreview: showPreview,
    ));
    final current = state.valueOrNull ?? const <Catatan>[];
    state = AsyncValue.data(
      current
          .map(
            (row) => row.id == id
                ? row.copyWith(
                    judul: judul,
                    isi: isi,
                    previewIsi: showPreview ? isi : '',
                    showPreview: showPreview,
                    hasFullIsi: true,
                    tanggal: tanggal,
                  )
                : row,
          )
          .toList(),
    );
    return true;
  }

  @override
  Future<bool> deleteCatatan(int id) async {
    deletedIds.add(id);
    final current = state.valueOrNull ?? const <Catatan>[];
    state = AsyncValue.data(
      current
          .map((row) => row.id == id ? row.copyWith(statusSampah: true) : row)
          .toList(),
    );
    return true;
  }

  @override
  Future<bool> restoreCatatan(int id) async {
    restoreIds.add(id);
    final pending = pendingRestoreCompleter;
    if (pending != null) {
      final ok = await pending.future;
      if (!ok) {
        return false;
      }
    }
    final current = state.valueOrNull ?? const <Catatan>[];
    state = AsyncValue.data(
      current
          .map((row) => row.id == id ? row.copyWith(statusSampah: false) : row)
          .toList(),
    );
    return true;
  }

  @override
  Future<CatatanPurgeResult> purgeCatatan(int id) async {
    purgedIds.add(id);
    final pending = pendingPurgeCompleter;
    if (pending != null) {
      final result = await pending.future;
      if (result == CatatanPurgeResult.failed) {
        return result;
      }
      final current = state.valueOrNull ?? const <Catatan>[];
      state = AsyncValue.data(current.where((row) => row.id != id).toList());
      return result;
    }
    final current = state.valueOrNull ?? const <Catatan>[];
    state = AsyncValue.data(current.where((row) => row.id != id).toList());
    return CatatanPurgeResult.deleted;
  }
}

User _testUser() => User(
  id: 7,
  name: 'Mahasiswa Uji',
  email: 'mhs@polylife.test',
  role: 'user',
  roleLabel: 'Pengguna',
);

ThemeData _themeFor(Brightness brightness) =>
    brightness == Brightness.dark ? AppTheme.darkTheme : AppTheme.lightTheme;

Widget _wrapCatatanApp({
  required Brightness brightness,
  required _FakeCatatanNotifier notifier,
  required Widget home,
}) {
  return ProviderScope(
    overrides: [
      userProvider.overrideWith((ref) => _testUser()),
      catatanProvider.overrideWith((ref) => notifier),
    ],
    child: MaterialApp(theme: _themeFor(brightness), home: home),
  );
}

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  for (final brightness in Brightness.values) {
    testWidgets(
      'list virtualizes notes, strips previews, and keeps hidden isi out of search (${brightness.name} 320x640)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        final notifier = _FakeCatatanNotifier([
          Catatan(
            id: 1,
            judul: 'Ringkasan Kuliah',
            isi: '## Bab 1\n\n- **Poin** penting \$10\n\n\\[\\int_0^1 x^2\\,dx\\]',
            previewIsi: '## Bab 1\n- **Poin** penting \$10',
            showPreview: true,
            hasFullIsi: true,
            tanggal: '2026-12-20',
            statusSampah: false,
          ),
          Catatan(
            id: 2,
            judul: 'Catatan Rahasia',
            isi: 'Token pribadi rahasia_xyz',
            previewIsi: 'Token pribadi rahasia_xyz',
            showPreview: false,
            hasFullIsi: true,
            tanggal: '2026-12-19',
            statusSampah: false,
          ),
          Catatan(
            id: 3,
            judul: 'Draf Lama',
            isi: 'Isi lama',
            previewIsi: 'Isi lama',
            showPreview: true,
            hasFullIsi: true,
            tanggal: '2026-12-18',
            statusSampah: true,
          ),
        ]);

        await tester.pumpWidget(
          _wrapCatatanApp(
            brightness: brightness,
            notifier: notifier,
            home: const CatatanListScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.byType(SliverList), findsOneWidget);
        expect(find.text('Sampah (1)'), findsOneWidget);
        expect(find.text('Catatan Baru'), findsOneWidget);

        expect(find.text('Bab 1 Poin penting \$10'), findsOneWidget);
        expect(find.text('Preview disembunyikan'), findsOneWidget);
        expect(find.textContaining('rahasia_xyz'), findsNothing);

        final searchField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == 'Cari catatan…',
        );
        expect(searchField, findsOneWidget);

        // Searching hidden isi/preview when showPreview == false must NEVER match.
        await tester.enterText(searchField, 'rahasia_xyz');
        await tester.pumpAndSettle();
        expect(find.text('Catatan Rahasia'), findsNothing);
        expect(find.text('Ringkasan Kuliah'), findsNothing);
        expect(find.text('Tidak ada catatan yang cocok'), findsOneWidget);

        await tester.tap(find.byTooltip('Hapus pencarian'));
        await tester.pumpAndSettle();
        expect(find.text('Ringkasan Kuliah'), findsOneWidget);
        expect(find.text('Catatan Rahasia'), findsOneWidget);

        // Searching by stripped listPreview matches visible preview only.
        await tester.enterText(searchField, 'Poin penting');
        await tester.pumpAndSettle();
        expect(find.text('Ringkasan Kuliah'), findsOneWidget);
        expect(find.text('Catatan Rahasia'), findsNothing);

        // Searching by title still matches hidden-preview note without leaking isi.
        await tester.enterText(searchField, 'Rahasia');
        await tester.pumpAndSettle();
        expect(find.text('Catatan Rahasia'), findsOneWidget);
        expect(find.text('Preview disembunyikan'), findsOneWidget);
        expect(find.textContaining('Token pribadi'), findsNothing);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CatatanNoteCard strips markdown previews and respects theme tokens (${brightness.name})',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        late BuildContext capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: _themeFor(brightness),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedContext = context;
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      CatatanNoteCard(
                        item: Catatan(
                          id: 10,
                          judul: 'Belanja Mingguan',
                          isi: '**Penting:** Beli kopi \$5.00',
                          previewIsi: '## **Penting:** Beli kopi \$5.00',
                          showPreview: true,
                          hasFullIsi: true,
                          tanggal: '2026-12-20',
                          statusSampah: false,
                        ),
                        onEdit: () {},
                        onDelete: () {},
                      ),
                      const SizedBox(height: 12),
                      CatatanNoteCard(
                        item: Catatan(
                          id: 11,
                          judul: 'Tersimpan',
                          isi: 'Rahasia kartu',
                          previewIsi: 'Rahasia kartu',
                          showPreview: false,
                          hasFullIsi: true,
                          tanggal: '2026-12-19',
                          statusSampah: false,
                        ),
                        onEdit: () {},
                        onDelete: () {},
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Penting: Beli kopi \$5.00'), findsOneWidget);
        expect(find.text('Preview disembunyikan'), findsOneWidget);
        expect(find.textContaining('Rahasia kartu'), findsNothing);

        final firstContainer = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(CatatanNoteCard).first,
                matching: find.byType(Container),
              )
              .first,
        );
        final decoration = firstContainer.decoration! as BoxDecoration;
        expect(decoration.color, capturedContext.appSurface);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'new note defaults showPreview to true, validates 180 chars / 36000 bytes, and saves on 320x640 with keyboard',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      final notifier = _FakeCatatanNotifier(const []);

      await tester.pumpWidget(
        _wrapCatatanApp(
          brightness: Brightness.light,
          notifier: notifier,
          home: const CatatanListScreen(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Catatan Baru'));
      await tester.pumpAndSettle();

      expect(find.text('Simpan'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Tulis'), findsOneWidget);
      expect(find.text('Pratinjau'), findsOneWidget);
      expect(find.text('Show raw'), findsNothing);

      final switchWidget = tester.widget<Switch>(find.byType(Switch));
      expect(switchWidget.value, isTrue);

      await tester.tap(find.text('Simpan'));
      await tester.pump();
      expect(find.text('Judul wajib diisi'), findsOneWidget);
      expect(find.text('Isi catatan wajib diisi'), findsOneWidget);

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'a' * 181);
      await tester.enterText(fields.at(1), 'é' * 18001);
      await tester.tap(find.text('Simpan'));
      await tester.pump();
      expect(find.text('Judul maksimal 180 karakter'), findsOneWidget);
      expect(
        find.text('Isi catatan terlalu panjang (maksimal 36.000 byte)'),
        findsOneWidget,
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.enterText(fields.at(0), 'Rangkuman Algoritma');
      await tester.enterText(fields.at(1), '# Judul\n\nKompleksitas **O(n)**.');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();

      expect(notifier.createdCalls, hasLength(1));
      expect(notifier.createdCalls.single.judul, 'Rangkuman Algoritma');
      expect(notifier.createdCalls.single.showPreview, isTrue);
      expect(find.text('Catatan berhasil ditambahkan.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'existing note opens in Read mode with Markdown/LaTeX, Show raw toggle, Edit slot parity, and Tulis/Pratinjau (${brightness.name} 320x640)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        const rawMarkdown =
            '## Materi\n\n- **Energi:** \\(\\frac{1}{2} m v^2\\)\n\n\\[\n\\int_0^1 x^2\\,dx\n\\]';
        final notifier = _FakeCatatanNotifier([
          Catatan(
            id: 42,
            judul: 'Fisika Dasar',
            isi: rawMarkdown,
            previewIsi: '',
            showPreview: false,
            hasFullIsi: true,
            tanggal: '2026-12-20',
            statusSampah: false,
          ),
        ]);

        await tester.pumpWidget(
          _wrapCatatanApp(
            brightness: brightness,
            notifier: notifier,
            home: const CatatanListScreen(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Fisika Dasar'));
        await tester.pumpAndSettle();

        // Read mode default assertions.
        expect(find.byType(CatatanFormScreen), findsOneWidget);
        expect(find.text('Edit'), findsOneWidget);
        expect(find.text('Simpan'), findsNothing);
        expect(find.text('Tulis'), findsNothing);
        expect(find.text('Pratinjau'), findsNothing);
        expect(find.text('Show raw'), findsOneWidget);
        expect(find.byType(PolyMarkdownView), findsOneWidget);
        expect(find.byType(Math), findsOneWidget);
        expect(find.text(rawMarkdown), findsNothing);

        // Toggle Show raw ON -> monospace SelectableText.
        await tester.tap(find.text('Show raw'));
        await tester.pumpAndSettle();
        expect(find.byType(PolyMarkdownView), findsNothing);
        final rawSelectable = find.ancestor(
          of: find.text(rawMarkdown),
          matching: find.byType(SelectableText),
        );
        expect(rawSelectable, findsOneWidget);
        final rawWidget = tester.widget<SelectableText>(rawSelectable);
        expect(rawWidget.style?.fontFamily, 'monospace');

        // Toggle Show raw OFF -> back to rendered Markdown/LaTeX.
        await tester.tap(find.text('Show raw'));
        await tester.pumpAndSettle();
        expect(find.byType(PolyMarkdownView), findsOneWidget);
        expect(find.byType(Math), findsOneWidget);

        // Measure Edit pill slot before switching to Edit mode.
        final actionKey = const ValueKey('catatan-header-primary-action');
        final readActionRect = tester.getRect(find.byKey(actionKey));

        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        // Edit mode assertions + exact top-right slot parity.
        expect(find.text('Simpan'), findsOneWidget);
        expect(find.text('Edit'), findsNothing);
        expect(tester.getRect(find.byKey(actionKey)), readActionRect);
        expect(find.text('Tulis'), findsOneWidget);
        expect(find.text('Pratinjau'), findsOneWidget);
        expect(find.text('Show raw'), findsNothing);
        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

        final bodyField = find.byType(TextFormField).last;
        await tester.enterText(
          bodyField,
          '$rawMarkdown\n\nTambahan **baris baru**.',
        );
        await tester.pump();

        // Switch to Pratinjau inside Edit mode.
        await tester.tap(find.text('Pratinjau'));
        await tester.pumpAndSettle();
        expect(find.byType(PolyMarkdownView), findsOneWidget);
        expect(find.text('Show raw'), findsOneWidget);
        expect(find.text('Tambahan baris baru.'), findsOneWidget);

        await tester.tap(find.text('Show raw'));
        await tester.pumpAndSettle();
        expect(
          find.text('$rawMarkdown\n\nTambahan **baris baru**.'),
          findsOneWidget,
        );

        // Switch back to Tulis and save.
        await tester.tap(find.text('Tulis'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Simpan'));
        await tester.pumpAndSettle();

        expect(notifier.updatedCalls, hasLength(1));
        expect(notifier.updatedCalls.single.showPreview, isFalse);
        expect(find.text('Catatan berhasil diperbarui.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'long-press Edit catatan opens directly in Edit mode and Read menu move-to-trash returns deleted',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      final notifier = _FakeCatatanNotifier([
        Catatan(
          id: 99,
          judul: 'Catatan Kuliah',
          isi: 'Isi lengkap catatan',
          previewIsi: 'Isi lengkap catatan',
          showPreview: true,
          hasFullIsi: true,
          tanggal: '2026-12-20',
          statusSampah: false,
        ),
      ]);

      await tester.pumpWidget(
        _wrapCatatanApp(
          brightness: Brightness.dark,
          notifier: notifier,
          home: const CatatanListScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Long-press -> Edit catatan -> opens in Edit mode.
      await tester.longPress(find.text('Catatan Kuliah'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit catatan'));
      await tester.pumpAndSettle();
      expect(find.text('Simpan'), findsOneWidget);
      expect(find.text('Tulis'), findsOneWidget);

      await tester.tap(find.byTooltip('Kembali'));
      await tester.pumpAndSettle();

      // Tap card -> Read mode -> menu -> Pindahkan ke sampah -> deleted result.
      await tester.tap(find.text('Catatan Kuliah'));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);

      await tester.tap(find.byTooltip('Opsi catatan'));
      await tester.pumpAndSettle();
      expect(find.text('Salin teks'), findsOneWidget);
      await tester.tap(find.text('Pindahkan ke sampah'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pindahkan'));
      await tester.pumpAndSettle();

      expect(notifier.deletedIds, [99]);
      expect(find.text('Catatan dipindahkan ke sampah.'), findsOneWidget);
      expect(find.text('Sampah (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'trash restore and purge guard double-taps and never pop host route when sheet is dismissed early',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      final restoreCompleter = Completer<bool>();
      final purgeCompleter = Completer<CatatanPurgeResult>();
      final notifier = _FakeCatatanNotifier([
        Catatan(
          id: 1,
          judul: 'Sampah Satu',
          isi: 'Isi 1',
          previewIsi: 'Isi 1',
          showPreview: true,
          hasFullIsi: true,
          tanggal: '2026-12-20',
          statusSampah: true,
        ),
        Catatan(
          id: 2,
          judul: 'Sampah Dua',
          isi: 'Isi 2',
          previewIsi: 'Isi 2',
          showPreview: true,
          hasFullIsi: true,
          tanggal: '2026-12-19',
          statusSampah: true,
        ),
      ]);
      notifier.pendingRestoreCompleter = restoreCompleter;
      notifier.pendingPurgeCompleter = purgeCompleter;

      await tester.pumpWidget(
        _wrapCatatanApp(
          brightness: Brightness.dark,
          notifier: notifier,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const CatatanListScreen(),
                      ),
                    );
                  },
                  child: const Text('Host Screen'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Host Screen'));
      await tester.pumpAndSettle();
      expect(find.byType(CatatanListScreen), findsOneWidget);

      // Open trash sheet and double-tap Pulihkan while in flight.
      await tester.tap(find.text('Sampah (2)'));
      await tester.pumpAndSettle();
      final restoreFinder = find.byTooltip('Pulihkan').first;
      await tester.tap(restoreFinder);
      await tester.pump();
      await tester.tap(restoreFinder, warnIfMissed: false);
      await tester.pump();
      expect(notifier.restoreIds, [1]);

      restoreCompleter.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Sampah Catatan'), findsNothing);
      expect(find.byType(CatatanListScreen), findsOneWidget);
      expect(find.text('Host Screen'), findsNothing);
      expect(find.text('Catatan dipulihkan dari sampah.'), findsOneWidget);

      // Reopen trash sheet, trigger Hapus permanen, dismiss sheet via scrim before completion.
      await tester.tap(find.text('Sampah (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Hapus permanen').first);
      await tester.pump();

      // Dismiss bottom sheet by tapping barrier scrim while purge is still in flight.
      await tester.tapAt(const Offset(16, 16));
      await tester.pump();

      purgeCompleter.complete(CatatanPurgeResult.deleted);
      await tester.pumpAndSettle();

      expect(notifier.purgedIds, [2]);
      expect(find.byType(CatatanListScreen), findsOneWidget);
      expect(find.text('Host Screen'), findsNothing);
      expect(find.text('Catatan dihapus permanen.'), findsOneWidget);
      expect(find.text('Sampah (0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
