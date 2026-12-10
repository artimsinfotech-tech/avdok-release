import 'package:material_ui/material_ui.dart';

class ModernColorPicker extends StatefulWidget {
  final Color initialColor;
  final ValueChanged<Color> onColorChanged;

  const ModernColorPicker({
    super.key,
    required this.initialColor,
    required this.onColorChanged,
  });

  @override
  State<ModernColorPicker> createState() => _ModernColorPickerState();
}

class _ModernColorPickerState extends State<ModernColorPicker> {
  late double _hue;
  late double _saturation;
  late double _value;
  late double _opacity;

  final TextEditingController _hexController = TextEditingController();
  final TextEditingController _opacityController = TextEditingController();

  late List<Color> _savedColors;

  @override
  void initState() {
    super.initState();
    final hsv = HSVColor.fromColor(widget.initialColor);
    _hue = hsv.hue;
    _saturation = hsv.saturation;
    _value = hsv.value;
    _opacity = widget.initialColor.a;

    _savedColors = [
      const Color(0xFFEF4444),
      const Color(0xFFF97316),
      const Color(0xFFF59E0B),
      const Color(0xFF10B981),
      const Color(0xFF06B6D4),
      const Color(0xFF3B82F6),
      const Color(0xFF6366F1),
      const Color(0xFFEC4899),
      const Color(0xFFF43F5E),
      const Color(0xFFA855F7),
      const Color(0xFF8B5CF6),
      const Color(0xFF0EA5E9),
      const Color(0xFF22C55E),
      const Color(0xFF84CC16),
    ];

    _updateTextControllers();
  }

  @override
  void dispose() {
    _hexController.dispose();
    _opacityController.dispose();
    super.dispose();
  }

  Color get _currentColor {
    return HSVColor.fromAHSV(_opacity, _hue, _saturation, _value).toColor();
  }

  void _updateColor() {
    widget.onColorChanged(_currentColor);
    _updateTextControllers();
  }

  void _updateTextControllers() {
    final hex = _currentColor
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .toUpperCase();
    final rgbHex = hex.substring(2); // Skip alpha AA
    if (_hexController.text.toUpperCase() != rgbHex) {
      _hexController.value = TextEditingValue(
        text: rgbHex,
        selection: TextSelection.collapsed(offset: rgbHex.length),
      );
    }

    final opacityPct = '${(_opacity * 100).round()}%';
    if (_opacityController.text != opacityPct) {
      _opacityController.value = TextEditingValue(
        text: opacityPct,
        selection: TextSelection.collapsed(offset: opacityPct.length),
      );
    }
  }

  void _onHexInput(String text) {
    text = text.replaceAll('#', '').trim();
    if (text.length == 6) {
      try {
        final color = Color(int.parse('FF$text', radix: 16));
        final hsv = HSVColor.fromColor(color);
        setState(() {
          _hue = hsv.hue;
          _saturation = hsv.saturation;
          _value = hsv.value;
        });
        widget.onColorChanged(_currentColor);
      } catch (_) {}
    }
  }

  void _onOpacityInput(String text) {
    text = text.replaceAll('%', '').trim();
    final val = double.tryParse(text);
    if (val != null) {
      setState(() {
        _opacity = (val / 100.0).clamp(0.0, 1.0);
      });
      widget.onColorChanged(_currentColor);
    }
  }

  void _addSavedColor() {
    final current = _currentColor;
    if (!_savedColors.any((c) => c.toARGB32() == current.toARGB32())) {
      setState(() {
        _savedColors.add(current);
      });
    }
  }

  void _handleSVChange(Offset localPosition, BoxConstraints constraints) {
    final double s = (localPosition.dx / constraints.maxWidth).clamp(0.0, 1.0);
    final double v = (1.0 - (localPosition.dy / constraints.maxHeight)).clamp(
      0.0,
      1.0,
    );
    setState(() {
      _saturation = s;
      _value = v;
      _updateColor();
    });
  }

  void _handleHueChange(double dx, double width) {
    if (width <= 0) return;
    final double h = ((dx / width) * 360.0).clamp(0.0, 360.0);
    setState(() {
      _hue = h;
      _updateColor();
    });
  }

  void _handleOpacityChange(double dx, double width) {
    if (width <= 0) return;
    final double op = (dx / width).clamp(0.0, 1.0);
    setState(() {
      _opacity = op;
      _updateColor();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Saturation/Value Box
        AspectRatio(
          aspectRatio: 1.6,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onPanDown: (details) =>
                    _handleSVChange(details.localPosition, constraints),
                onPanUpdate: (details) =>
                    _handleSVChange(details.localPosition, constraints),
                child: Stack(
                  children: [
                    // Base hue color
                    Container(
                      decoration: BoxDecoration(
                        color: HSVColor.fromAHSV(1.0, _hue, 1.0, 1.0).toColor(),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    // Saturation gradient (white overlay)
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        gradient: const LinearGradient(
                          colors: [Colors.white, Colors.transparent],
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                        ),
                      ),
                    ),
                    // Value gradient (black overlay)
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        gradient: const LinearGradient(
                          colors: [Colors.transparent, Colors.black],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                    ),
                    // Cursor/Indicator
                    Positioned(
                      left: (_saturation * constraints.maxWidth) - 8,
                      top: ((1.0 - _value) * constraints.maxHeight) - 8,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 4,
                              spreadRadius: 0.5,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),

        // 2. Hue Slider
        const Text(
          'Hue',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 6),
        AspectRatio(
          aspectRatio: 25,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return GestureDetector(
                onPanDown: (details) =>
                    _handleHueChange(details.localPosition.dx, width),
                onPanUpdate: (details) =>
                    _handleHueChange(details.localPosition.dx, width),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFFFF0000),
                            Color(0xFFFFFF00),
                            Color(0xFF00FF00),
                            Color(0xFF00FFFF),
                            Color(0xFF0000FF),
                            Color(0xFFFF00FF),
                            Color(0xFFFF0000),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: ((_hue / 360.0) * width).clamp(0.0, width) - 8,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: HSVColor.fromAHSV(
                            1.0,
                            _hue,
                            1.0,
                            1.0,
                          ).toColor(),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        // 3. Opacity Slider
        const Text(
          'Opacity',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 6),
        AspectRatio(
          aspectRatio: 25,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final baseColor = HSVColor.fromAHSV(
                1.0,
                _hue,
                _saturation,
                _value,
              ).toColor();
              return GestureDetector(
                onPanDown: (details) =>
                    _handleOpacityChange(details.localPosition.dx, width),
                onPanUpdate: (details) =>
                    _handleOpacityChange(details.localPosition.dx, width),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: const CustomPaint(
                        painter: CheckeredPainter(),
                        child: SizedBox.expand(),
                      ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(
                          colors: [Colors.transparent, baseColor],
                        ),
                      ),
                    ),
                    Positioned(
                      left: (_opacity * width).clamp(0.0, width) - 8,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: baseColor.withValues(alpha: _opacity),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),

        // 4. Hex & Opacity Text Inputs
        Row(
          children: [
            // Dropdown style selector for HEX
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
                borderRadius: BorderRadius.circular(6),
                color: isDark ? Colors.grey.shade800 : Colors.grey.shade50,
              ),
              child: Row(
                children: [
                  Text(
                    'Hex',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.unfold_more_rounded,
                    size: 14,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Hex value text field
            Expanded(
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                  ),
                  borderRadius: BorderRadius.circular(6),
                  color: isDark ? Colors.grey.shade900 : Colors.white,
                ),
                alignment: Alignment.center,
                child: Row(
                  children: [
                    Text(
                      '#',
                      style: TextStyle(
                        color: isDark
                            ? Colors.grey.shade500
                            : Colors.grey.shade400,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        selectAllOnFocus: false,
                        controller: _hexController,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                          letterSpacing: 0.5,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: _onHexInput,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Opacity percentage field
            Container(
              width: 64,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                border: Border.all(
                  color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
                borderRadius: BorderRadius.circular(6),
                color: isDark ? Colors.grey.shade900 : Colors.white,
              ),
              alignment: Alignment.center,
              child: TextField(
                selectAllOnFocus: false,
                controller: _opacityController,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                onChanged: _onOpacityInput,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // 5. Saved Colors section
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Saved colors:',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
              ),
            ),
            InkWell(
              onTap: _addSavedColor,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  children: [
                    Icon(
                      Icons.add_rounded,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      'Add',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: _savedColors.map((color) {
            final isSelected = color.toARGB32() == _currentColor.toARGB32();
            return GestureDetector(
              onTap: () {
                final hsv = HSVColor.fromColor(color);
                setState(() {
                  _hue = hsv.hue;
                  _saturation = hsv.saturation;
                  _value = hsv.value;
                  _opacity = color.a;
                  _updateTextControllers();
                });
                widget.onColorChanged(_currentColor);
              },
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected
                        ? theme.colorScheme.primary
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    border: Border.all(
                      color: isDark
                          ? Colors.grey.shade800
                          : Colors.grey.shade300,
                      width: 1,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class CheckeredPainter extends CustomPainter {
  const CheckeredPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.grey.withValues(alpha: 0.15);
    const double sizeSquare = 6.0;
    for (double y = 0; y < size.height; y += sizeSquare * 2) {
      for (double x = 0; x < size.width; x += sizeSquare * 2) {
        canvas.drawRect(Rect.fromLTWH(x, y, sizeSquare, sizeSquare), paint);
        canvas.drawRect(
          Rect.fromLTWH(x + sizeSquare, y + sizeSquare, sizeSquare, sizeSquare),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

Future<Color?> showModernColorPicker({
  required BuildContext context,
  required Color initialColor,
}) {
  Color selectedColor = initialColor;
  return showDialog<Color>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);

      return Dialog(
        backgroundColor: theme.cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          width: 360,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Color Picker',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    splashRadius: 18,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ModernColorPicker(
                initialColor: initialColor,
                onColorChanged: (color) {
                  selectedColor = color;
                },
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, selectedColor),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: theme.colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    child: const Text('Select'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
