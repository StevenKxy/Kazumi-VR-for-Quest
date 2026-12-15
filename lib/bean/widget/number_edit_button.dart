import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keep the keypad in the same Navigator as the slider, including XR panels.
class NumberEditButton extends StatelessWidget {
  const NumberEditButton({
    super.key,
    required this.title,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.decimals = 0,
    this.scale = 1,
  });

  final Widget title;
  final String label;
  final double value;
  final double min;
  final double max;
  final int decimals;
  final double scale;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
      backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    onPressed: () async {
      final result = await showDialog<double>(
        context: context,
        useRootNavigator: false,
        builder: (_) => _Keypad(this),
      );
      if (context.mounted && result != null) onChanged(result / scale);
    },
    icon: const Icon(Icons.edit_outlined, size: 16),
    label: Text(
      label,
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    ),
  );
}

class _Keypad extends StatefulWidget {
  const _Keypad(this.field);
  final NumberEditButton field;

  @override
  State<_Keypad> createState() => _KeypadState();
}

class _KeypadState extends State<_Keypad> {
  NumberEditButton get field => widget.field;
  late final controller = TextEditingController(
    text: (field.value * field.scale).toStringAsFixed(field.decimals),
  );
  late final pattern = RegExp(
    field.decimals == 0
        ? r'^-?\d{0,6}$'
        : '^-?\\d{0,6}(?:\\.\\d{0,${field.decimals}})?\$',
  );

  @override
  void initState() {
    super.initState();
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _key(String key) {
    final text = controller.text;
    final selection = controller.selection;
    var start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    if (key == '清空') {
      controller.clear();
      return;
    }
    if (key == '±') {
      if (start == 0 && end == text.length) {
        controller.text = '-';
      } else {
        controller.text = text.startsWith('-') ? text.substring(1) : '-$text';
      }
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      return;
    }
    if (key == '⌫') {
      if (start == end && start > 0) start--;
      key = '';
    }
    if (key == '.' && start == 0) key = '0.';
    final next = text.replaceRange(start, end, key);
    if (!pattern.hasMatch(next)) return;
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + key.length),
    );
  }

  Widget _button(String key) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: () => _key(key),
        child: key == '⌫' ? const Icon(Icons.backspace_outlined) : Text(key),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final low = field.min * field.scale;
    final high = field.max * field.scale;
    final range =
        '${low.toStringAsFixed(field.decimals)} – ${high.toStringAsFixed(field.decimals)}';
    return AlertDialog(
      insetPadding: const EdgeInsets.all(12),
      title: field.title,
      scrollable: true,
      content: SizedBox(
        width: 284,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.none,
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (old, next) => pattern.hasMatch(next.text) ? next : old,
                ),
              ],
              decoration: InputDecoration(
                labelText: range,
                border: const OutlineInputBorder(),
                prefixIcon: field.min < 0
                    ? IconButton(
                        onPressed: () => _key('±'),
                        icon: const Text('±', style: TextStyle(fontSize: 22)),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            for (final row in [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
              [field.decimals > 0 ? '.' : '清空', '0', '⌫'],
            ])
              Row(children: row.map(_button).toList()),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, entry, _) {
            final number = double.tryParse(entry.text);
            final valid = number != null && number >= low && number <= high;
            return FilledButton(
              onPressed: valid ? () => Navigator.pop(context, number) : null,
              child: const Text('确定'),
            );
          },
        ),
      ],
    );
  }
}
