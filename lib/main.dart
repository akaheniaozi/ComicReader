import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/catalog_index.dart';
import 'core/download_worker.dart';
import 'core/browse_cache.dart';
import 'core/image_loader.dart';
import 'core/net.dart';
import 'core/probe_log.dart';
import 'core/store.dart';
import 'core/site_session.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

@pragma('vm:entry-point')
Future<void> downloadMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DownloadWorker().start();
}

@pragma('vm:entry-point')
Future<void> catalogMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CatalogIndex.background();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preview = HomePreview();
  final startupHome = preview.read();
  final store = await MangaStore.load();
  final net = Net();
  await SiteSession.restore(net, store);
  final catalog = CatalogIndex();
  final api = BilimangaApi(net: net, preview: preview, catalog: catalog)
    ..prepareHome(startupHome, loggedIn: store.loggedIn);
  final images = MangaImages(net);
  unawaited(images.init());
  runApp(MangaApp(api: api, store: store, images: images));
  if (store.loggedIn) unawaited(SiteSession.sync(api, store));
  unawaited(catalog.start());
  unawaited(cleanLegacyProbeLogs());
}

class MangaApp extends StatefulWidget {
  const MangaApp({
    super.key,
    required this.api,
    required this.store,
    required this.images,
  });

  final BilimangaApi api;
  final MangaStore store;
  final MangaImages images;

  @override
  State<MangaApp> createState() => _MangaAppState();
}

class _MangaAppState extends State<MangaApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didHaveMemoryPressure() {
    widget.images.clear();
    widget.api.releaseBookCache();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return MangaScope(
      api: widget.api,
      store: store,
      images: widget.images,
      child: ValueListenableBuilder<String>(
        valueListenable: store.themeChanges,
        builder: (context, mode, _) => ValueListenableBuilder<bool>(
          valueListenable: store.simplified,
          builder: (context, simple, _) => MaterialApp(
            locale: simple
                ? const Locale.fromSubtags(
                    languageCode: 'zh',
                    scriptCode: 'Hans',
                    countryCode: 'CN',
                  )
                : const Locale.fromSubtags(
                    languageCode: 'zh',
                    scriptCode: 'Hant',
                    countryCode: 'TW',
                  ),
            title: simple ? '漫画库' : '漫畫庫',
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [
              Locale.fromSubtags(
                languageCode: 'zh',
                scriptCode: 'Hans',
                countryCode: 'CN',
              ),
              Locale.fromSubtags(
                languageCode: 'zh',
                scriptCode: 'Hant',
                countryCode: 'TW',
              ),
            ],
            debugShowCheckedModeBanner: false,
            theme: mangaTheme(Brightness.light),
            darkTheme: mangaTheme(Brightness.dark),
            themeMode: switch (mode) {
              'light' => ThemeMode.light,
              'dark' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            home: const MangaShell(),
          ),
        ),
      ),
    );
  }
}
