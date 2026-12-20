import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/services/file_picker_service.dart';
import '../../../domain/models/lecture.dart';
import '../../../domain/models/subject.dart';
import '../../../routing/app_navigator.dart';
import '../../../utils/result.dart';
import '../../core/ui/core_ui.dart';
import '../../study/widgets/subject_widgets.dart' show SubjectDialog;
import '../view_models/pdf_destination_view_model.dart';

enum _Destination { library, study }

class PdfDestinationScreen extends StatefulWidget {
  const PdfDestinationScreen({
    super.key,
    required this.name,
    required this.viewModel,
  });

  final String name;
  final PdfDestinationViewModel viewModel;

  @override
  State<PdfDestinationScreen> createState() => _PdfDestinationScreenState();
}

class _PdfDestinationScreenState extends State<PdfDestinationScreen> {
  _Destination? _active;
  bool _opening = false;

  void _highlight(_Destination destination, bool active) {
    if (!mounted) return;
    if (active) {
      setState(() => _active = destination);
    } else if (_active == destination) {
      setState(() => _active = null);
    }
  }

  Future<void> _open(_Destination destination) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final Lecture? lecture;
      if (destination == _Destination.library) {
        final file = await widget.viewModel.staged;
        if (!mounted) return;
        if (file is! Ok<SelectedFile>) {
          _unavailable(context);
          return;
        }
        lecture = await AppNavigator.openIncomingBook(context, file.value);
      } else {
        lecture = await Navigator.of(context).push<Lecture>(
          MaterialPageRoute(
            builder: (_) => _IncomingStudyScreen(
              name: widget.name,
              viewModel: widget.viewModel,
            ),
          ),
        );
      }
      if (mounted && lecture != null) Navigator.of(context).pop(lecture);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final direction = Directionality.of(context);
    final pointsLeft =
        _active != null &&
        (_active == _Destination.study) == (direction == TextDirection.rtl);

    return StudyScaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(21, 23, 21, 25),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PdfFileLabel(name: widget.name),
                  const SizedBox(height: 24),
                  _OwlGuide(
                    prompt: s.incomingPdfDestination,
                    pointing: _active != null,
                    pointsLeft: pointsLeft,
                  ),
                  const SizedBox(height: 9),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _DestinationButton(
                          icon: AppIcons.libraryTab,
                          title: s.incomingPdfLibrary,
                          subtitle: s.incomingPdfAsBook,
                          onActive: (value) =>
                              _highlight(_Destination.library, value),
                          onTap: _opening
                              ? null
                              : () => _open(_Destination.library),
                        ),
                      ),
                      SizedBox(
                        height: 126,
                        child: VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: AppColors.line,
                        ),
                      ),
                      Expanded(
                        child: _DestinationButton(
                          icon: AppIcons.study,
                          title: s.incomingPdfStudy,
                          subtitle: s.incomingPdfAsChapter,
                          onActive: (value) =>
                              _highlight(_Destination.study, value),
                          onTap: _opening
                              ? null
                              : () => _open(_Destination.study),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 19),
                  Center(
                    child: _opening
                        ? const SizedBox(
                            height: 48,
                            child: Center(
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        : TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: Text(
                              s.cancel,
                              style: AppText.label.copyWith(
                                color: AppColors.muted,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OwlGuide extends StatelessWidget {
  const _OwlGuide({
    required this.prompt,
    required this.pointing,
    required this.pointsLeft,
  });

  final String prompt;
  final bool pointing;
  final bool pointsLeft;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final tint = StudyTone.purple;
    final bubble = Color.alphaBlend(
      tint.withValues(alpha: AppColors.isDark ? .17 : .11),
      StudyTone.background,
    );

    return Column(
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: reducedMotion ? 1 : 0, end: 1),
          duration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOut,
          builder: (_, value, child) => Opacity(
            opacity: .7 + .3 * value,
            child: Transform.translate(
              offset: Offset(0, 3 * (1 - value)),
              child: child,
            ),
          ),
          child: Stack(
            alignment: Alignment.bottomCenter,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                bottom: -4,
                child: Transform.rotate(
                  angle: math.pi / 4,
                  child: ColoredBox(
                    color: bubble,
                    child: const SizedBox.square(dimension: 9),
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: bubble,
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  child: Text(
                    prompt,
                    textAlign: TextAlign.center,
                    style: AppText.title.copyWith(color: tint),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox.square(
          dimension: 169,
          child: ExcludeSemantics(
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedOpacity(
                  opacity: pointing ? 0 : 1,
                  duration: reducedMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: reducedMotion ? 1 : 0, end: 1),
                    duration: reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 1150),
                    builder: (_, value, child) {
                      final nod = math.sin(value * 2 * math.pi) * (1 - value);
                      return Transform.rotate(
                        angle: -.055 * nod,
                        alignment: Alignment.bottomCenter,
                        child: Transform.translate(
                          offset: Offset(0, -3 * nod),
                          child: child,
                        ),
                      );
                    },
                    child: Image.asset(
                      'assets/owl/ouli_thinking.png',
                      cacheWidth: 400,
                      errorBuilder: _fallbackOwl,
                    ),
                  ),
                ),
                AnimatedOpacity(
                  opacity: pointing ? 1 : 0,
                  duration: reducedMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 120),
                  child: Transform.flip(
                    flipX: pointsLeft,
                    child: Image.asset(
                      'assets/owl/ouli_pointing.png',
                      cacheWidth: 400,
                      errorBuilder: _fallbackOwl,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Widget _fallbackOwl(BuildContext context, Object error, StackTrace? stack) =>
    Image.asset(
      owlSaluteImage,
      cacheWidth: 320,
      errorBuilder: (_, _, _) => Center(
        child: AppIcon(AppIcons.pdf, size: 52, color: StudyTone.purple),
      ),
    );

class _DestinationButton extends StatefulWidget {
  const _DestinationButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onActive,
    required this.onTap,
  });

  final AppIconData icon;
  final String title;
  final String subtitle;
  final ValueChanged<bool> onActive;
  final VoidCallback? onTap;

  @override
  State<_DestinationButton> createState() => _DestinationButtonState();
}

class _DestinationButtonState extends State<_DestinationButton> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  bool get _active => _pressed || _hovered || _focused;

  void _change({bool? pressed, bool? hovered, bool? focused}) {
    final previous = _active;
    setState(() {
      _pressed = pressed ?? _pressed;
      _hovered = hovered ?? _hovered;
      _focused = focused ?? _focused;
    });
    if (previous != _active) widget.onActive(_active);
  }

  @override
  Widget build(BuildContext context) {
    final tint = StudyTone.purple;
    final active = _active && widget.onTap != null;
    final color = active ? Color.lerp(tint, AppColors.ink, .16)! : tint;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    return Material(
      type: MaterialType.transparency,
      child: Listener(
        onPointerDown: (_) {
          if (widget.onTap != null) _change(pressed: true);
        },
        onPointerUp: (_) => _change(pressed: false),
        onPointerCancel: (_) => _change(pressed: false),
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => _change(hovered: value),
          onFocusChange: (value) => _change(focused: value),
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 126),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedScale(
                    scale: !reducedMotion && _pressed && active ? 1.07 : 1,
                    duration: reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 120),
                    curve: Curves.easeOut,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (active)
                          ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: 3,
                              sigmaY: 3,
                            ),
                            child: AppIcon(
                              widget.icon,
                              size: 40,
                              color: tint.withValues(alpha: .65),
                            ),
                          ),
                        AppIcon(widget.icon, size: 40, color: color),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.title,
                    style: AppText.headline.copyWith(fontSize: 17),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: AppText.caption.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PdfFileLabel extends StatelessWidget {
  const _PdfFileLabel({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 13),
        child: Row(
          children: [
            SizedBox(
              width: 35,
              child: AppIcon(
                AppIcons.pdf,
                size: 22,
                color: Tint.pdf.foreground,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textDirection: textDirectionFor(name),
                    style: AppText.label.copyWith(color: AppColors.ink),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    name.split('.').last.toUpperCase(),
                    style: AppText.caption.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      Divider(height: 1, thickness: 1, color: AppColors.line),
    ],
  );
}

class _IncomingStudyScreen extends StatefulWidget {
  const _IncomingStudyScreen({required this.name, required this.viewModel});

  final String name;
  final PdfDestinationViewModel viewModel;

  @override
  State<_IncomingStudyScreen> createState() => _IncomingStudyScreenState();
}

class _IncomingStudyScreenState extends State<_IncomingStudyScreen> {
  bool _busy = false;
  late Future<Result<void>>? _loading = widget.viewModel.subjects.isLoaded
      ? null
      : widget.viewModel.subjects.load();

  Future<void> _save({int? subjectId, SubjectDraft? newSubject}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final staged = await widget.viewModel.staged;
      if (!mounted) return;
      if (staged is Err<SelectedFile>) {
        _unavailable(context);
        return;
      }
      final result = await widget.viewModel.saveToStudy(
        subjectId: subjectId,
        newSubject: newSubject,
      );
      if (!mounted) return;
      switch (result) {
        case Ok(:final value):
          Navigator.of(context).pop(value);
        case Err():
          showAppMessage(
            context,
            AppStrings.of(context).filesNotSaved,
            tone: MessageTone.error,
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newSubject() async {
    final draft = await SubjectDialog.show(
      context,
      pickImage: context.read<FilePickerService>().pickImage,
    );
    if (mounted && draft != null) await _save(newSubject: draft);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final subjects = widget.viewModel.subjects;
    return PopScope(
      canPop: !_busy,
      child: StudyScaffold(
        body: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(21, 12, 21, 30),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverList.list(
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: CircleAction(
                            icon: AppIcons.previous,
                            tooltip: MaterialLocalizations.of(context)
                                .backButtonTooltip,
                            onPressed: () {
                              if (!_busy) Navigator.of(context).pop();
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          s.incomingPdfChooseSubject,
                          style: AppText.display,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          s.incomingPdfStudyHint,
                          style: AppText.body.copyWith(color: AppColors.muted),
                        ),
                        const SizedBox(height: 21),
                        _PdfFileLabel(name: widget.name),
                        if (_busy) const LinearProgressIndicator(minHeight: 2),
                        const SizedBox(height: 12),
                      ],
                    ),
                    FutureBuilder<Result<void>>(
                      future: _loading,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const SliverToBoxAdapter(
                            child: Center(child: CircularProgressIndicator()),
                          );
                        }
                        if (snapshot.data is Err<void>) {
                          return SliverToBoxAdapter(
                            child: TextButton(
                              onPressed: () =>
                                  setState(() => _loading = subjects.load()),
                              child: Text(s.filesNotSaved),
                            ),
                          );
                        }
                        return ListenableBuilder(
                          listenable: subjects,
                          builder: (context, _) {
                            final items = subjects.subjects;
                            return SliverList.builder(
                              itemCount: items.length + 1,
                              itemBuilder: (context, index) {
                                if (index < items.length) {
                                  final subject = items[index];
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: AppIcon(
                                      AppIcons.study,
                                      color: StudyTone.purple,
                                    ),
                                    title: Text(
                                      subject.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: AppIcon(
                                      AppIcons.chevron,
                                      color: StudyTone.purple,
                                    ),
                                    onTap: _busy
                                        ? null
                                        : () => _save(subjectId: subject.id),
                                  );
                                }
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: AppIcon(
                                    AppIcons.add,
                                    color: StudyTone.purple,
                                  ),
                                  title: Text(
                                    s.newSubject,
                                    style: AppText.headline.copyWith(
                                      color: StudyTone.purple,
                                    ),
                                  ),
                                  onTap: _busy ? null : _newSubject,
                                );
                              },
                            );
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _unavailable(BuildContext context) => showAppMessage(
  context,
  AppStrings.of(context).incomingPdfUnavailable,
  tone: MessageTone.error,
);
