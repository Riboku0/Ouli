import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/ui/core_ui.dart';
import '../home/view_models/home_view_model.dart';
import '../home/widgets/home_screen.dart';
import '../dashboard/view_models/dashboard_view_model.dart';
import '../dashboard/widgets/dashboard_screen.dart';
import '../study/view_models/study_view_model.dart';
import '../study/widgets/study_screen.dart';
import 'floating_nav_bar.dart';

// الهيكل الرئيسي: ثلاث صفحات + شريط التنقل العائم.
// كل صفحة لها ViewModel خاص بها يُنشأ مرة واحدة ويعيش طوال عمر التطبيق.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  HomeViewModel? _home;
  StudyViewModel? _study;
  late final DashboardViewModel _dashboard;
  final _pages = List<Widget?>.filled(3, null);

  @override
  void initState() {
    super.initState();
    _motion =
        AnimationController(vsync: this, value: 1, duration: tabMotionDuration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted) {
              setState(() => _moving.clear());
            }
          });

    _dashboard = DashboardViewModel(
      lectures: context.read(),
      subjects: context.read(),
      progress: context.read(),
      stats: context.read(),
      settings: context.read(),
    );
    _pages[0] = DashboardScreen(viewModel: _dashboard, onOpenTab: _openTab);
  }

  // Keep each tab mounted. Only the moving surfaces participate in the slide.
  late final AnimationController _motion;
  final _moving = <int>{};
  final _slides = List<Animation<Offset>>.generate(
    3,
    (i) => AlwaysStoppedAnimation(Offset(i == 0 ? 0 : 1, 0)),
  );

  void _moveTo(int index) {
    final starts = [for (final slide in _slides) slide.value];
    // A parked page enters from its logical side. Visible pages retain their
    // current positions, even when the user changes target mid-transition.
    if (starts[index].dx.abs() >= 1) {
      starts[index] = Offset((index - _index).sign.toDouble(), 0);
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    _motion.stop();
    _moving.clear();
    final progress = _motion.drive(CurveTween(curve: tabMotionCurve));
    for (var i = 0; i < _pages.length; i++) {
      final start = starts[i];
      final end = Offset((start.dx - starts[index].dx).sign, 0);
      // Skip intermediate tabs on a direct jump from Home to Library.
      if (!reduced &&
          _pages[i] != null &&
          start != end &&
          (i == index || start.dx.abs() < 1)) {
        _moving.add(i);
        _slides[i] = Tween<Offset>(begin: start, end: end).animate(progress);
      } else {
        _slides[i] = AlwaysStoppedAnimation(
          Offset((i - index).sign.toDouble(), 0),
        );
      }
    }
    setState(() => _index = index);
    if (_moving.isNotEmpty) _motion.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _motion.isAnimating) {
      _motion.value = 1;
    }
  }

  void _openTab(int index) {
    if (index == _index) return;
    if (index == 1 && _study == null) {
      final model = StudyViewModel(
        subjects: context.read(),
        progress: context.read(),
        picker: context.read(),
        settings: context.read(),
      );
      _study = model;
      _pages[1] = StudyScreen(viewModel: model);
    }
    if (index == 2 && _home == null) {
      final model = HomeViewModel(
        lectures: context.read(),
        progress: context.read(),
        settings: context.read(),
        bookmarks: context.read(),
      );
      _home = model;
      _pages[2] = HomeScreen(viewModel: model, onOpenTab: _openTab);
    }
    _moveTo(index);
  }

  @override
  void dispose() {
    _motion.dispose();
    _home?.dispose();
    _study?.dispose();
    _dashboard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);

    return Scaffold(
      extendBody: true,
      backgroundColor: AppColors.background,
      body: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final i in [
              for (var i = 0; i < _pages.length; i++)
                if (i != _index) i,
              _index,
            ])
              Offstage(
                key: ValueKey(i),
                offstage: i != _index && !_moving.contains(i),
                child: ExcludeFocus(
                  excluding: i != _index,
                  child: ExcludeSemantics(
                    excluding: i != _index,
                    child: IgnorePointer(
                      ignoring: i != _index,
                      child: SlideTransition(
                        position: _slides[i],
                        textDirection: Directionality.of(context),
                        child: TickerMode(
                          enabled: i == _index,
                          child: RepaintBoundary(
                            child: _pages[i] ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: FloatingNavBar(
        items: [
          NavItem(AppIcons.home, s.home),
          NavItem(AppIcons.study, s.study),
          NavItem(AppIcons.libraryTab, s.library),
        ],
        index: _index,
        onChanged: _openTab,
      ),
    );
  }
}
