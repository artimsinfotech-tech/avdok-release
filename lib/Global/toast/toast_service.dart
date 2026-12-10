import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';

enum ToastType { success, error }

class ToastData {
  final String id;
  final String message;
  final ToastType type;

  ToastData({required this.id, required this.message, required this.type});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ToastData &&
          runtimeType == other.runtimeType &&
          message == other.message &&
          type == other.type;

  @override
  int get hashCode => message.hashCode ^ type.hashCode;
}

class ToastService {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static OverlayEntry? _overlayEntry;
  static final List<ToastData> _activeToasts = [];
  static final _toastContainerKey = GlobalKey<_ToastContainerState>();
  static int _idCounter = 0;

  static void show(String message, {ToastType type = ToastType.success}) {
    final state = navigatorKey.currentState;
    if (state == null) return;

    final overlay = state.overlay;
    if (overlay == null) return;

    // Duplication Check
    final isDuplicate = _activeToasts.any(
      (t) => t.message == message && t.type == type,
    );
    if (isDuplicate) return;

    final id = '${DateTime.now().millisecondsSinceEpoch}_${_idCounter++}';
    final data = ToastData(id: id, message: message, type: type);
    _activeToasts.add(data);

    if (_overlayEntry == null) {
      _overlayEntry = OverlayEntry(
        builder: (context) => _ToastContainer(
          key: _toastContainerKey,
          onEmpty: () {
            _overlayEntry?.remove();
            _overlayEntry = null;
          },
        ),
      );
      overlay.insert(_overlayEntry!);
    } else {
      _toastContainerKey.currentState?.addToast(data);
    }
  }

  static void _removeToast(String id) {
    _activeToasts.removeWhere((t) => t.id == id);
  }
}

class _ToastContainer extends StatefulWidget {
  final VoidCallback onEmpty;

  const _ToastContainer({super.key, required this.onEmpty});

  @override
  State<_ToastContainer> createState() => _ToastContainerState();
}

class _ToastContainerState extends State<_ToastContainer> {
  final List<ToastData> _toasts = List.from(ToastService._activeToasts);

  void addToast(ToastData data) {
    if (mounted) {
      setState(() {
        _toasts.add(data);
      });
    }
  }

  void _onDismiss(String id) {
    if (!mounted) return;
    _toasts.removeWhere((t) => t.id == id);
    ToastService._removeToast(id);
    if (_toasts.isEmpty) {
      widget.onEmpty();
    }
    if (_toasts.isNotEmpty && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = AppBreakpoints.isCompact(context);
    final width = MediaQuery.sizeOf(context).width;

    return Positioned(
      bottom: 30,
      right: isCompact ? null : 30,
      left: isCompact ? 30 : null,
      width: isCompact ? width - 60 : null,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: isCompact
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.end,
          children: _toasts.map((data) {
            return Padding(
              key: ValueKey(data.id),
              padding: const EdgeInsets.only(top: 10),
              child: _ToastWidget(
                data: data,
                isCompact: isCompact,
                onDismiss: () => _onDismiss(data.id),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _ToastWidget extends StatefulWidget {
  final ToastData data;
  final bool isCompact;
  final VoidCallback onDismiss;

  const _ToastWidget({
    required this.data,
    required this.isCompact,
    required this.onDismiss,
  });

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _offsetAnimation;
  late Animation<double> _opacityAnimation;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );

    _offsetAnimation = Tween<Offset>(
      begin: widget.isCompact ? const Offset(0.0, 1.2) : const Offset(1.2, 0.0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));

    _opacityAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeIn));

    _controller.forward();

    _timer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        _dismiss();
      }
    });
  }

  void _dismiss() async {
    if (_controller.isAnimating &&
        _controller.status == AnimationStatus.reverse) {
      return;
    }
    await _controller.reverse();
    if (mounted) {
      widget.onDismiss();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final accentColor = widget.data.type == ToastType.success
        ? Colors.green
        : Colors.red;
    final icon = widget.data.type == ToastType.success
        ? Icons.check_circle
        : Icons.error;

    return SlideTransition(
      position: _offsetAnimation,
      child: FadeTransition(
        opacity: _opacityAnimation,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accentColor.withValues(alpha: 0.5),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.3 : 0.08,
                ),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accentColor, size: 22),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  widget.data.message,
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
