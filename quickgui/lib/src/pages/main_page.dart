import 'package:flutter/material.dart';
import 'package:gettext_i18n/gettext_i18n.dart';
import 'package:window_size/window_size.dart';

import '../widgets/left_menu.dart';
import 'downloader_page.dart';
import 'manager.dart';

class MainPage extends StatefulWidget {
  const MainPage({super.key});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  final GlobalKey<ManagerBodyState> _managerKey = GlobalKey<ManagerBodyState>();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    setWindowTitle(
        context.t('Quickgui : a Flutter frontend for Quickget and Quickemu'));
  }

  @override
  Widget build(BuildContext context) {
    GettextLocalizations.of(context).enableExceptions(false);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('Main menu')),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        actions: [
          IconButton(
            icon: const Icon(Icons.folder_open),
            tooltip: '选择虚拟机目录',
            onPressed: () => _managerKey.currentState?.pickWorkingDirectory(),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新状态',
            onPressed: () => _managerKey.currentState?.refreshNow(),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
              ),
              icon: const Icon(Icons.add_circle_outline),
              label: Text(context.t('Create new machines')),
              onPressed: () {
                Navigator.of(context).push(
                  PageRouteBuilder(
                    fullscreenDialog: true,
                    pageBuilder: (context, animation1, animation2) =>
                        const DownloaderPage(),
                    transitionDuration: Duration.zero,
                  ),
                );
              },
            ),
          ),
        ],
      ),
      drawer: const LeftMenu(),
      body: ManagerBody(key: _managerKey),
    );
  }
}
