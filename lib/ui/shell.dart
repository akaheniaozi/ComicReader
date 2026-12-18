import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'home_page.dart';
import 'download_page.dart';
import 'widgets.dart';
import 'account_menu.dart';
import 'shelf_page.dart';
import 'web_search_page.dart';

class MangaShell extends StatefulWidget {
  const MangaShell({super.key});

  @override
  State<MangaShell> createState() => _MangaShellState();
}

class _MangaShellState extends State<MangaShell> {
  final GlobalKey<WebSearchPageState> _searchKey =
      GlobalKey<WebSearchPageState>();
  int _index = 0;
  int _origin = 0;

  final _visited = <int>{0};

  void _select(int index) {
    if (index == _index) {
      if (index == 3) _searchKey.currentState?.focusInput();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  void _openSearchTab() {
    if (_index == 3) return;
    _origin = _index;
    _select(3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchKey.currentState?.focusInput();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tabs = <Widget>[
      ListenableBuilder(
        listenable: MangaScope.of(context).store,
        builder: (context, _) => HomePage(
          key: ValueKey(MangaScope.of(context).store.loggedIn),
          onOpenSearch: _openSearchTab,
        ),
      ),
      const ShelfPage(),
      DownloadPage(account: const AccountButton(), active: _index == 2),
      WebSearchPage(key: _searchKey, onClose: () => _select(_origin)),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: <Widget>[
            for (var i = 0; i < tabs.length; i++)
              TickerMode(
                enabled: _index == i,
                child: _visited.contains(i) ? tabs[i] : const SizedBox.shrink(),
              ),
          ],
        ),
        bottomNavigationBar: _index == 3
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _select,
                destinations: <Widget>[
                  NavigationDestination(
                    icon: const Icon(Icons.explore_outlined),
                    selectedIcon: const Icon(Icons.explore),
                    label: ui(context, '發現'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.bookmark_border),
                    selectedIcon: const Icon(Icons.bookmark),
                    label: ui(context, '書架'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.downloading_outlined),
                    selectedIcon: const Icon(Icons.download_for_offline),
                    label: ui(context, '下載'),
                  ),
                ],
              ),
      ),
    );
  }
}
