import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../widgets/liquid_glass.dart';
import 'page_kit.dart';
import 'pill_button.dart';

/// The parts the settings pages share, so every row of every settings page
/// lines up: icons in one column, labels in the next, controls at the end.

/// A titled block of rows on the raised surface, with hairlines between.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    required this.title,
    required this.children,
    super.key,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 10),
          child: Text(
            title.toUpperCase(),
            style: AppType.kicker.copyWith(color: palette.mutedText),
          ),
        ),
        // Beta89: no glass on the big grouped cards — glass on a big
        // grouped card loses the glassmorphic look, so the card is a plain
        // surface with a hairline border and the glass moves to the
        // header ([GlassHeaderRow]).
        PlainGroupCard(
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.card),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                for (var i = 0; i < children.length; i++) ...<Widget>[
                  children[i],
                  if (i != children.length - 1)
                    Divider(height: 1, thickness: 1, color: palette.hairline),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The app's switch, Samsung One UI style: a pill track with a knob that
/// slides from one end to the other. On is the gold accent (the theme's
/// accent, never white-on-white); off is a plain dark track with a muted
/// knob. The whole switch taps, and the row around it ([SwitchRow]) taps
/// too.
class AppSwitch extends StatelessWidget {
  const AppSwitch({required this.value, required this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool>? onChanged;

  static const _width = 52.0;
  static const _height = 32.0;
  static const _knob = 24.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final onChanged = this.onChanged;
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged(!value) : null,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: enabled ? 1 : .45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: _width,
            height: _height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: value ? accent : palette.idleFillStrong,
              border: Border.all(
                color: value
                    ? LiquidGlass.accentOf(context).withValues(alpha: 0.5)
                    : Colors.white.withValues(alpha: 0.08),
                width: 1,
              ),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Container(
                  width: _knob,
                  height: _knob,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Color(0x40000000),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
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

/// A row that turns something on or off; the whole row toggles.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: ListRow(
          icon: icon,
          label: label,
          subtitle: subtitle,
          showsNext: false,
          onTap: onChanged == null ? null : () => onChanged(!value),
          trailing: ExcludeSemantics(
            child: AppSwitch(value: value, onChanged: onChanged),
          ),
        ),
      ),
    );
  }
}

/// A row showing the current choice, which opens a sheet of the others.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListRow(
      icon: icon,
      label: label,
      subtitle: subtitle,
      value: options[value] ?? '',
      onTap: () => _choose(context),
    );
  }

  Future<void> _choose(BuildContext context) async {
    final selected = await showAppSheet<T>(
      context,
      builder: (sheetContext) {
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .75,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(sheetContext).bottom + AppSpace.lg,
            ),
            children: <Widget>[
              SheetTitle(label),
              for (final option in options.entries)
                SelectableRow(
                  label: option.value,
                  selected: option.key == value,
                  onTap: () => Navigator.pop(sheetContext, option.key),
                ),
            ],
          ),
        );
      },
    );
    if (selected != null) onChanged(selected);
  }
}

/// The heading at the top of a settings sheet.
///
/// Beta108 item 3(a): the header is distinct from the options — the
/// bold title, then a divider, then the options. The header used to
/// run straight into the options with nothing between them, so the
/// sheet read as one flat list with no difference between header and
/// options. Shared by every title-led sheet (Theme mode, App mode,
/// colour picker, changelogs, ...), so the treatment is the same
/// everywhere.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding:
              EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter, AppSpace.sm),
          child: Text(
            title,
            style: AppType.sectionHeader.copyWith(
              fontFamily: AppType.bold,
              color: palette.foreground,
            ),
          ),
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: palette.hairline,
          indent: gutter,
          endIndent: gutter,
        ),
        const SizedBox(height: AppSpace.sm),
      ],
    );
  }
}

/// A chosen colour, as a small ringed dot at the end of a row. It shows the
/// real colour on purpose.
class ColorDot extends StatelessWidget {
  const ColorDot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: palette.idleFillStrong, width: 1.5),
      ),
    );
  }
}

/// Opens a colour picker in a sheet; returns the saved colour, or null.
Future<Color?> showColorPickerSheet(
  BuildContext context, {
  required Color initialColor,
  required String title,
  bool enableAlpha = false,
}) =>
    showAppSheet<Color>(
      context,
      builder: (_) => _ColorPickerSheet(
        initialColor: initialColor,
        title: title,
        enableAlpha: enableAlpha,
      ),
    );

class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({
    required this.initialColor,
    required this.title,
    required this.enableAlpha,
  });

  final Color initialColor;
  final String title;
  final bool enableAlpha;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late Color _color = widget.initialColor;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SheetTitle(widget.title),
            Center(
              child: ColorPicker(
                pickerColor: _color,
                onColorChanged: (color) => setState(() => _color = color),
                enableAlpha: widget.enableAlpha,
                hexInputBar: true,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.xxl),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: PillButton(
                      label: tr('cancel'),
                      glass: true,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: PillButton(
                      label: tr('save'),
                      glass: true,
                      primary: true,
                      onPressed: () => Navigator.pop(context, _color),
                    ),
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

/// A language's flag, at the size of a row icon.
class LanguageFlag extends StatelessWidget {
  const LanguageFlag(this.emoji, {super.key});

  final String emoji;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 24,
        height: 24,
        child: Center(
          child: Text(
            emoji,
            style: const TextStyle(fontSize: 20, height: 1),
            textScaler: TextScaler.noScaling,
          ),
        ),
      );
}

/// One of a list of options, with a check at the end on the chosen one.
class SelectableRow extends StatelessWidget {
  const SelectableRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.leading,
    super.key,
  });

  final String label;
  final String? subtitle;
  final Widget? leading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: ListRow(
        label: label,
        subtitle: subtitle,
        leading: leading,
        showsNext: false,
        onTap: onTap,
        trailing: selected
            ? Icon(
                PhosphorIcons.check(PhosphorIconsStyle.bold),
                size: 20,
                color: LiquidGlass.accentOf(context),
              )
            : null,
      ),
    );
  }
}
