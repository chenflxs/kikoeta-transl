import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n/strings.dart';
import 'theme.dart';

const Duration _kDropdownOpenDuration = Duration(milliseconds: 180);
const Duration _kDropdownCloseDuration = Duration(milliseconds: 130);
const Curve _kDropdownOpenCurve = Curves.easeOutCubic;
const Curve _kDropdownCloseCurve = Curves.easeInCubic;
const double _kDropdownClosedScale = 0.96;
const double _kDropdownSlideDistance = 6.0;
const double _kDropdownCloseSlideDistance = 4.0;

Palette paletteOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

/// Layout and card spacing follow Kikoeta's dictation translation page.
class KtPage extends StatelessWidget {
  final String title;
  final String? description;
  final List<Widget> actions;
  final List<Widget> children;
  final List<Widget>? secondaryChildren;
  final Widget? footer;
  final bool columns;

  const KtPage({
    super.key,
    required this.title,
    this.description,
    this.actions = const [],
    required this.children,
    this.secondaryChildren,
    this.footer,
    this.columns = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final allChildren = [...children, ...?secondaryChildren];
        final wide =
            columns && constraints.maxWidth >= 900 && allChildren.length > 1;
        Widget column(Iterable<Widget> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, item) in items.indexed) ...[
              if (index != 0) const SizedBox(height: 14),
              item,
            ],
          ],
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                primary: false,
                padding: EdgeInsets.zero,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: p.text,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (actions.isNotEmpty) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 6,
                            runSpacing: 6,
                            children: actions,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      description!,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: column(
                            secondaryChildren != null
                                ? children
                                : [
                                    for (var i = 0; i < children.length; i += 2)
                                      children[i],
                                  ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: column(
                            secondaryChildren ??
                                [
                                  for (var i = 1; i < children.length; i += 2)
                                    children[i],
                                ],
                          ),
                        ),
                      ],
                    )
                  else
                    for (final (index, item) in allChildren.indexed) ...[
                      if (index != 0) const SizedBox(height: 14),
                      item,
                    ],
                  if (footer != null) ...[const SizedBox(height: 14), footer!],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class KtSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  final Widget? action;

  const KtSection({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Material(
      color: p.surface,
      animationDuration: Duration.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ?action,
              ],
            ),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      ),
    );
  }
}

InputDecoration ktInputDecoration(
  BuildContext context,
  String label, {
  String? hint,
}) {
  final p = paletteOf(context);
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(11),
    borderSide: BorderSide(color: color),
  );
  return InputDecoration(
    labelText: label,
    labelStyle: TextStyle(
      fontFamily: 'SarasaUI',
      fontSize: 11.5,
      color: p.muted,
    ),
    hintText: hint,
    hintStyle: TextStyle(fontFamily: 'SarasaUI', fontSize: 12, color: p.dim),
    filled: true,
    fillColor: p.surface2,
    border: border(p.line),
    enabledBorder: border(p.line),
    disabledBorder: border(p.line),
    focusedBorder: border(p.accent),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
  );
}

class KtRow extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? sub;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showDivider;

  const KtRow({
    super.key,
    this.icon,
    required this.title,
    this.sub,
    this.trailing,
    this.onTap,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final content = Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: p.line)),
            )
          : null,
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: p.accent),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 2),
                  Text(sub!, style: TextStyle(fontSize: 11, color: p.dim)),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}

class KtSwitchRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String sub;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool showDivider;
  final bool enabled;

  const KtSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.value,
    required this.onChanged,
    this.showDivider = true,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return KtRow(
      icon: icon,
      title: title,
      sub: sub,
      showDivider: showDivider,
      onTap: enabled ? () => onChanged(!value) : null,
      trailing: Switch(
        value: value,
        onChanged: enabled ? onChanged : null,
        activeTrackColor: p.accent,
      ),
    );
  }
}

class KtField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool obscure;
  final int maxLines;
  final TextInputType? keyboardType;
  final Widget? suffixIcon;

  const KtField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.obscure = false,
    this.maxLines = 1,
    this.keyboardType,
    this.suffixIcon,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        maxLines: obscure ? 1 : maxLines,
        keyboardType: keyboardType,
        style: TextStyle(fontFamily: 'SarasaUI', fontSize: 13, color: p.text),
        decoration: ktInputDecoration(
          context,
          label,
          hint: hint,
        ).copyWith(suffixIcon: suffixIcon),
      ),
    );
  }
}

class KtChoiceRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String sub;
  final bool selected;
  final VoidCallback onTap;
  final bool showDivider;

  const KtChoiceRow({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    required this.selected,
    required this.onTap,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return KtRow(
      icon: icon,
      title: title,
      sub: sub,
      showDivider: showDivider,
      onTap: onTap,
      trailing: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        size: 20,
        color: selected ? p.accent : p.dim,
      ),
    );
  }
}

class KtComboField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final List<String> options;
  final Map<String, String>? labels;
  final ValueChanged<String>? onChanged;

  const KtComboField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.options = const [],
    this.labels,
    this.onChanged,
  });

  @override
  State<KtComboField> createState() => _KtComboFieldState();
}

class _KtComboFieldState extends State<KtComboField>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _overlay = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final Object _tapGroupId = Object();
  late final AnimationController _anim;
  bool _isOpen = false;
  bool _openUpward = false;
  double _menuWidth = 320;
  double _menuMaxHeight = 360;
  bool _keyHandlerAttached = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: _kDropdownOpenDuration,
      reverseDuration: _kDropdownCloseDuration,
    )..addStatusListener(_onAnimStatus);
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (_isOpen &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeMenu();
      return true;
    }
    return false;
  }

  void _attachKeyHandler() {
    if (_keyHandlerAttached) return;
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _keyHandlerAttached = true;
  }

  void _detachKeyHandler() {
    if (!_keyHandlerAttached) return;
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _keyHandlerAttached = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    _anim.duration = disableAnimations
        ? Duration.zero
        : _kDropdownOpenDuration;
    _anim.reverseDuration = disableAnimations
        ? Duration.zero
        : _kDropdownCloseDuration;
  }

  @override
  void didUpdateWidget(KtComboField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isOpen && _visible().isEmpty) {
      _closeMenu();
    }
  }

  @override
  void dispose() {
    _detachKeyHandler();
    _anim.removeStatusListener(_onAnimStatus);
    _anim.dispose();
    super.dispose();
  }

  void _onAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_isOpen && _overlay.isShowing) {
      _overlay.hide();
    }
  }

  List<String> _visible() {
    final text = widget.controller.text.trim();
    if (text.isEmpty || widget.options.contains(text)) {
      return widget.options;
    }
    final query = text.toLowerCase();
    return [
      for (final option in widget.options)
        if (_match(option, query)) option,
    ];
  }

  bool _match(String option, String query) {
    final label = widget.labels?[option] ?? option;
    return option.toLowerCase().contains(query) ||
        label.toLowerCase().contains(query);
  }

  String _labelOf(String option) => widget.labels?[option] ?? option;

  void _updatePlacement() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final mq = MediaQuery.of(context);
    final topLeft = box.localToGlobal(Offset.zero);
    final bottom = topLeft.dy + box.size.height;
    final usableBottom =
        mq.size.height - mq.viewInsets.bottom - mq.padding.bottom - 8;
    final usableTop = mq.padding.top + 8;
    final spaceBelow = (usableBottom - bottom - 6).clamp(0.0, mq.size.height);
    final spaceAbove = (topLeft.dy - usableTop - 6).clamp(0.0, mq.size.height);
    _openUpward = spaceBelow < 180 && spaceAbove > spaceBelow;
    final available = _openUpward ? spaceAbove : spaceBelow;
    _menuMaxHeight = available.clamp(120.0, 360.0);
    _menuWidth = box.size.width.clamp(280.0, 420.0);
  }

  void _openMenu() {
    if (_visible().isEmpty) return;
    _updatePlacement();
    _attachKeyHandler();
    if (!_overlay.isShowing) {
      _overlay.show();
    }
    if (!_isOpen) {
      setState(() => _isOpen = true);
    }
    _anim.forward();
  }

  void _closeMenu() {
    _detachKeyHandler();
    if (!_isOpen && !_overlay.isShowing) return;
    if (_isOpen) {
      setState(() => _isOpen = false);
    }
    if (_anim.value == 0.0) {
      if (_overlay.isShowing) _overlay.hide();
    } else {
      _anim.reverse();
    }
  }

  void _toggleMenu() {
    if (_isOpen) {
      _closeMenu();
    } else {
      _openMenu();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final hasOptions = widget.options.isNotEmpty;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: CallbackShortcuts(
        bindings: {
          if (_isOpen)
            const SingleActivator(LogicalKeyboardKey.escape): _closeMenu,
        },
        child: TapRegion(
          groupId: _tapGroupId,
          onTapOutside: (_) {
            if (_isOpen) _closeMenu();
          },
          child: CompositedTransformTarget(
            link: _link,
            child: OverlayPortal(
              controller: _overlay,
              overlayChildBuilder: (_) {
                final visible = _visible();
                return Positioned.fill(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: CompositedTransformFollower(
                      link: _link,
                      showWhenUnlinked: false,
                      targetAnchor: _openUpward
                          ? Alignment.topLeft
                          : Alignment.bottomLeft,
                      followerAnchor: _openUpward
                          ? Alignment.bottomLeft
                          : Alignment.topLeft,
                      offset: Offset(0, _openUpward ? -6 : 6),
                      child: TapRegion(
                        groupId: _tapGroupId,
                        child: _KtAnimatedSurface(
                          animation: _anim,
                          openUpward: _openUpward,
                          scaleAlignment: _openUpward
                              ? Alignment.bottomLeft
                              : Alignment.topLeft,
                          child: Material(
                            type: MaterialType.card,
                            color: p.surface,
                            surfaceTintColor: Colors.transparent,
                            shadowColor: Colors.black.withValues(alpha: .28),
                            elevation: 14,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(color: p.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: _menuWidth,
                                maxWidth: 420,
                                maxHeight: _menuMaxHeight,
                              ),
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 6,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final option in visible)
                                      _KtMenuOptionTile(
                                        label: _labelOf(option),
                                        selected:
                                            widget.controller.text.trim() ==
                                            option,
                                        onTap: () {
                                          widget.controller.text = option;
                                          widget.onChanged?.call(option);
                                          _closeMenu();
                                          setState(() {});
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: TextField(
                controller: widget.controller,
                style: TextStyle(
                  fontFamily: 'SarasaUI',
                  color: p.text,
                  fontSize: 13,
                ),
                onChanged: (value) {
                  widget.onChanged?.call(value);
                  if (_isOpen) {
                    if (_visible().isEmpty) {
                      _closeMenu();
                    } else {
                      setState(() {});
                    }
                  }
                },
                decoration:
                    ktInputDecoration(
                      context,
                      widget.label,
                      hint:
                          widget.hint ??
                          (hasOptions ? context.l10n.comboInputHint : null),
                    ).copyWith(
                      suffixIcon: IconButton(
                        tooltip: hasOptions
                            ? context.l10n.openList
                            : context.l10n.noPresetOptions,
                        iconSize: 21,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        onPressed: hasOptions ? _toggleMenu : null,
                        icon: AnimatedRotation(
                          turns: _isOpen ? 0.5 : 0.0,
                          duration: disableAnimations
                              ? Duration.zero
                              : _kDropdownOpenDuration,
                          curve: _kDropdownOpenCurve,
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: hasOptions ? p.muted : p.dim,
                          ),
                        ),
                      ),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KtSelectField<T> extends StatefulWidget {
  final String label;
  final T value;
  final List<T> values;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;

  const KtSelectField({
    super.key,
    required this.label,
    required this.value,
    required this.values,
    required this.labelOf,
    required this.onChanged,
  });

  @override
  State<KtSelectField<T>> createState() => _KtSelectFieldState<T>();
}

class _KtSelectFieldState<T> extends State<KtSelectField<T>> {
  final GlobalKey _fieldKey = GlobalKey();
  bool _isOpen = false;

  Future<void> _openMenu() async {
    if (_isOpen || widget.values.isEmpty) return;
    final box = _fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final triggerRect = topLeft & box.size;
    final current = widget.values.contains(widget.value) ? widget.value : null;

    setState(() => _isOpen = true);
    final selected = await Navigator.of(context).push<T>(
      _KtDropdownRoute<T>(
        triggerRect: triggerRect,
        values: widget.values,
        current: current,
        labelOf: widget.labelOf,
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: Navigator.of(context).context,
        ),
        disableAnimations: MediaQuery.disableAnimationsOf(context),
      ),
    );
    if (!mounted) return;
    setState(() => _isOpen = false);
    if (selected != null) {
      widget.onChanged(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final current = widget.values.contains(widget.value) ? widget.value : null;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        key: _fieldKey,
        onTap: widget.values.isNotEmpty ? _openMenu : null,
        borderRadius: BorderRadius.circular(11),
        child: InputDecorator(
          isFocused: _isOpen,
          decoration: ktInputDecoration(context, widget.label).copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 14,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  current != null ? widget.labelOf(current) : '',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'SarasaUI',
                    fontSize: 13,
                    color: p.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: _isOpen ? 0.5 : 0.0,
                duration: disableAnimations
                    ? Duration.zero
                    : _kDropdownOpenDuration,
                curve: _kDropdownOpenCurve,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 21,
                  color: p.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KtMenuOptionTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _KtMenuOptionTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      hoverColor: p.accent.withValues(alpha: .10),
      highlightColor: p.accent.withValues(alpha: .18),
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? p.accent.withValues(alpha: .10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'SarasaUI',
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.accent : p.text,
                ),
              ),
            ),
            if (selected)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.check_rounded, size: 18, color: p.accent),
              ),
          ],
        ),
      ),
    );
  }
}

class _KtAnimatedSurface extends StatefulWidget {
  final Animation<double> animation;
  final bool openUpward;
  final Alignment scaleAlignment;
  final Widget child;

  const _KtAnimatedSurface({
    required this.animation,
    required this.openUpward,
    required this.scaleAlignment,
    required this.child,
  });

  @override
  State<_KtAnimatedSurface> createState() => _KtAnimatedSurfaceState();
}

class _KtAnimatedSurfaceState extends State<_KtAnimatedSurface> {
  late CurvedAnimation _curved = _createCurve();

  CurvedAnimation _createCurve() => CurvedAnimation(
    parent: widget.animation,
    curve: _kDropdownOpenCurve,
    reverseCurve: _kDropdownCloseCurve.flipped,
  );

  @override
  void didUpdateWidget(_KtAnimatedSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _curved.dispose();
      _curved = _createCurve();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sign = widget.openUpward ? 1.0 : -1.0;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _curved,
        child: widget.child,
        builder: (context, child) {
          final t = _curved.value.clamp(0.0, 1.0);
          if (t == 0.0) return const SizedBox.shrink();
          final closing = widget.animation.status == AnimationStatus.reverse;
          final slide =
              (1.0 - t) *
              (closing
                  ? _kDropdownCloseSlideDistance
                  : _kDropdownSlideDistance) *
              sign;
          return IgnorePointer(
            ignoring: closing,
            child: Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, slide),
                child: Transform.scale(
                  scale: ui.lerpDouble(_kDropdownClosedScale, 1.0, t)!,
                  alignment: widget.scaleAlignment,
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _KtDropdownRoute<T> extends PopupRoute<T> {
  final Rect triggerRect;
  final List<T> values;
  final T? current;
  final String Function(T value) labelOf;
  final CapturedThemes capturedThemes;
  final bool disableAnimations;

  _KtDropdownRoute({
    required this.triggerRect,
    required this.values,
    required this.current,
    required this.labelOf,
    required this.capturedThemes,
    required this.disableAnimations,
  });

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Dismiss';
  @override
  Duration get transitionDuration =>
      disableAnimations ? Duration.zero : _kDropdownOpenDuration;
  @override
  Duration get reverseTransitionDuration =>
      disableAnimations ? Duration.zero : _kDropdownCloseDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final p = paletteOf(context);
    final mq = MediaQuery.of(context);
    const edge = 8.0;
    const gap = 6.0;
    final spaceBelow =
        (mq.size.height - mq.padding.bottom - edge - (triggerRect.bottom + gap))
            .clamp(0.0, mq.size.height);
    final spaceAbove = (triggerRect.top - gap - (mq.padding.top + edge)).clamp(
      0.0,
      mq.size.height,
    );
    final openUpward = spaceBelow < 220 && spaceAbove > spaceBelow;
    final maxH = (openUpward ? spaceAbove : spaceBelow).clamp(80.0, 360.0);

    final menu = _KtAnimatedSurface(
      animation: animation,
      openUpward: openUpward,
      scaleAlignment: openUpward ? Alignment.bottomLeft : Alignment.topLeft,
      child: Material(
        type: MaterialType.card,
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.black.withValues(alpha: .24),
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(color: p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: triggerRect.width,
            maxWidth: triggerRect.width,
            maxHeight: maxH,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in values)
                  _KtMenuOptionTile(
                    label: labelOf(item),
                    selected: item == current,
                    onTap: () => Navigator.of(context).pop(item),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: Builder(
        builder: (_) => capturedThemes.wrap(
          CustomSingleChildLayout(
            delegate: _KtDropdownLayoutDelegate(
              triggerRect: triggerRect,
              screenPadding: mq.padding,
              openUpward: openUpward,
              maxAvailableHeight: maxH,
            ),
            child: menu,
          ),
        ),
      ),
    );
  }
}

class _KtDropdownLayoutDelegate extends SingleChildLayoutDelegate {
  final Rect triggerRect;
  final EdgeInsets screenPadding;
  final bool openUpward;
  final double maxAvailableHeight;

  const _KtDropdownLayoutDelegate({
    required this.triggerRect,
    required this.screenPadding,
    required this.openUpward,
    required this.maxAvailableHeight,
  });

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW =
        (constraints.maxWidth - screenPadding.horizontal - 16).clamp(120.0, constraints.maxWidth);
    return BoxConstraints(maxWidth: maxW, maxHeight: maxAvailableHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const edge = 8.0;
    const gap = 6.0;
    final minLeft = screenPadding.left + edge;
    final maxRight = size.width - screenPadding.right - edge;
    final minTop = screenPadding.top + edge;
    final maxBottom = size.height - screenPadding.bottom - edge;

    final left = triggerRect.left.clamp(
      minLeft,
      (maxRight - childSize.width).clamp(minLeft, maxRight),
    );
    var top = openUpward
        ? triggerRect.top - gap - childSize.height
        : triggerRect.bottom + gap;
    top = top.clamp(minTop, (maxBottom - childSize.height).clamp(minTop, maxBottom));
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_KtDropdownLayoutDelegate old) =>
      triggerRect != old.triggerRect ||
      screenPadding != old.screenPadding ||
      openUpward != old.openUpward ||
      maxAvailableHeight != old.maxAvailableHeight;
}
