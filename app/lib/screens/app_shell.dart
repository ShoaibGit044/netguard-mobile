import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/app_services.dart';
import '../services/connection_service.dart';
import '../theme.dart';
import '../utils/formatters.dart';

// One entry of the footer navigation (and of the Home page tiles).
class NavPage {
  final String path;
  final String label;
  final String title;
  final String subtitle;
  final IconData icon;

  const NavPage(this.path, this.label, this.title, this.subtitle, this.icon);
}

const List<NavPage> navPages = [
  NavPage('/', 'Home', 'NetGuard', 'Overview of the live link', Icons.home_outlined),
  NavPage('/throughput', 'Throughput', 'Throughput', 'Traffic speed over time', Icons.show_chart),
  NavPage('/protocols', 'Protocols', 'Protocols', 'Share of each protocol or device', Icons.pie_chart_outline),
  NavPage('/talkers', 'Talkers', 'Top talkers', 'Who sends and receives most', Icons.leaderboard_outlined),
  NavPage('/packets', 'Packets', 'Live packets', 'Filter, inspect and capture', Icons.list_alt),
  NavPage('/heatmap', 'Heatmap', 'Adjacency heatmap', 'Traffic from device to device', Icons.grid_on),
  NavPage('/topology', 'Topology', 'Topology map', 'Devices and their links', Icons.hub_outlined),
  NavPage('/alerts', 'Alerts', 'Alerts', 'Intrusion detection: what looked suspicious',
      Icons.gpp_maybe_outlined),
  NavPage('/sessions', 'Sessions', 'Saved sessions', 'Summaries you saved to the cloud', Icons.history),
];

NavPage pageForLocation(String location) {
  for (NavPage page in navPages) {
    if (page.path == location) return page;
  }
  return navPages.first;
}

// The frame around every page: a header (title and buttons), the page, and a
// footer (connection status line and the navigation bar).
// It also starts the live connection while the signed-in screens are open.
class AppShell extends StatefulWidget {
  final String location;
  final Widget child;

  const AppShell({super.key, required this.location, required this.child});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  @override
  void initState() {
    super.initState();
    AppServices.traffic.start();
  }

  @override
  void dispose() {
    AppServices.traffic.stop();
    super.dispose();
  }

  Future<void> logout() async {
    AppServices.traffic.stop();
    await AppServices.auth.logout();
  }

  @override
  Widget build(BuildContext context) {
    NavPage page = pageForLocation(widget.location);
    bool onHome = page.path == '/';

    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            leading: onHome
                ? Icon(Icons.shield_outlined, color: context.colors.primary)
                : IconButton(
                    tooltip: 'Back to Home',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => context.go('/'),
                  ),
            title: Text(page.title),
            actions: [
              if (AppServices.traffic.isOwner)
                IconButton(
                  tooltip: 'Registered users',
                  icon: const Icon(Icons.people_outline),
                  onPressed: () => context.push('/users'),
                ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => context.push('/settings'),
              ),
              IconButton(
                tooltip: 'Logout',
                icon: const Icon(Icons.logout),
                onPressed: logout,
              ),
            ],
          ),
          body: Column(
            children: [
              if (AppServices.connection.backendSource == 'simulate') const _FakeTrafficNotice(),
              Expanded(child: widget.child),
            ],
          ),
          bottomNavigationBar: _Footer(location: widget.location),
        );
      },
    );
  }
}

// Shown on every page while the backend makes up traffic (--source simulate),
// so fake data is never mistaken for a real capture.
class _FakeTrafficNotice extends StatelessWidget {
  const _FakeTrafficNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: context.warn.withValues(alpha: 0.15),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: context.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Fake traffic (test mode): this is not your network. '
              'Switch to "Real traffic" on Home to see your own traffic.',
              style: TextStyle(fontSize: 12, color: context.warn),
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatefulWidget {
  final String location;

  const _Footer({required this.location});

  @override
  State<_Footer> createState() => _FooterState();
}

class _FooterState extends State<_Footer> {
  static const double itemWidth = 78;
  final ScrollController scroll = ScrollController();

  @override
  void didUpdateWidget(covariant _Footer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  // Keeps the highlighted item visible when the bar is wider than the screen.
  void _scrollToSelected() {
    if (!scroll.hasClients) return;
    int index = navPages.indexWhere((page) => page.path == widget.location);
    if (index < 0) return;
    double target = index * itemWidth - (scroll.position.viewportDimension - itemWidth) / 2;
    double clamped = target.clamp(0.0, scroll.position.maxScrollExtent).toDouble();
    scroll.animateTo(clamped, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.colors.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            const _StatusLine(),
            SizedBox(
              height: 58,
              child: ListView(
                controller: scroll,
                scrollDirection: Axis.horizontal,
                children: [
                  for (NavPage page in navPages)
                    _NavItem(
                      page: page,
                      selected: page.path == widget.location,
                      width: itemWidth,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final NavPage page;
  final bool selected;
  final double width;

  const _NavItem({required this.page, required this.selected, required this.width});

  @override
  Widget build(BuildContext context) {
    Color color = selected ? context.colors.primary : context.muted;
    return InkWell(
      onTap: () => context.go(page.path),
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(page.icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(page.label,
                style: TextStyle(
                    fontSize: 11, color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
          ],
        ),
      ),
    );
  }
}

// "Connected - Remote PC [LAN] - 85 pkt/s - 410 Kbps - Capture ON"
class _StatusLine extends StatelessWidget {
  const _StatusLine();

  @override
  Widget build(BuildContext context) {
    // its own listener: a const widget would otherwise not redraw with the data
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => _line(context),
    );
  }

  Widget _line(BuildContext context) {
    var traffic = AppServices.traffic;
    Color color;
    String text;
    switch (traffic.status) {
      case ConnectionStatus.connected:
        color = context.good;
        text = 'Connected';
        break;
      case ConnectionStatus.connecting:
        color = context.warn;
        text = 'Connecting...';
        break;
      case ConnectionStatus.disconnected:
        color = context.bad;
        text = 'Disconnected';
        break;
    }
    var latest = traffic.history.latest;
    List<String> parts = [text, traffic.settings.sourceLabel];
    if (latest != null && traffic.status == ConnectionStatus.connected) {
      parts.add('${latest.packetsPerSec.toStringAsFixed(0)} pkt/s');
      parts.add(formatRate(latest.totalKbps));
    }
    if (traffic.status == ConnectionStatus.connected) {
      parts.add(traffic.capture.enabled ? 'Capture ON' : 'Capture OFF');
      if (traffic.capture.filterActive) parts.add('Filtered');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        children: [
          Icon(Icons.circle, size: 9, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              parts.join('  -  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: context.soft),
            ),
          ),
        ],
      ),
    );
  }
}
