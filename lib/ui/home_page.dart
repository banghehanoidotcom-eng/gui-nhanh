import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/constants.dart';
import '../core/platform_bridge.dart';
import 'receive_tab.dart';
import 'send_tab.dart';
import 'settings_tab.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static const List<Widget> _pages = [ReceiveTab(), SendTab(), SettingsTab()];

  void _select(int i) => AppState.instance.tabIndex.value = i;

  Widget _body(int index) {
    return IndexedStack(
      index: index,
      children: [
        for (var i = 0; i < _pages.length; i++)
          TickerMode(enabled: i == index, child: _pages[i]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = ValueListenableBuilder<int>(
      valueListenable: AppState.instance.tabIndex,
      builder: (context, index, _) => _build(context, index),
    );
    if (!Platform.isAndroid) return page;
    // Android: nút Quay lại ở màn hình chính đưa app xuống nền (như nút Home) thay vì đóng hẳn,
    // để lượt gửi/nhận đang chạy không bị cắt và app vẫn sẵn sàng nhận tệp.
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) PlatformBridge.moveToBackground();
      },
      child: page,
    );
  }

  Widget _build(BuildContext context, int index) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final cs = Theme.of(context).colorScheme;

    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                selectedIndex: index,
                onDestinationSelected: _select,
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 20),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        child: const Icon(Icons.bolt),
                      ),
                      const SizedBox(height: 6),
                      Text(kAppName, style: Theme.of(context).textTheme.labelMedium),
                    ],
                  ),
                ),
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.download_outlined),
                    selectedIcon: Icon(Icons.download),
                    label: Text('Nhận'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.send_outlined),
                    selectedIcon: Icon(Icons.send),
                    label: Text('Gửi'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('Cài đặt'),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: _body(index)),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(child: _body(index)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.download_outlined),
            selectedIcon: Icon(Icons.download),
            label: 'Nhận',
          ),
          NavigationDestination(
            icon: Icon(Icons.send_outlined),
            selectedIcon: Icon(Icons.send),
            label: 'Gửi',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Cài đặt',
          ),
        ],
      ),
    );
  }
}
