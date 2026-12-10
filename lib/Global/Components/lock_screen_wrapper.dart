import 'package:avdok/services/biometric_service.dart';
import 'package:material_ui/material_ui.dart';

class LockScreenWrapper extends StatefulWidget {
  final Widget child;

  const LockScreenWrapper({super.key, required this.child});

  @override
  State<LockScreenWrapper> createState() => _LockScreenWrapperState();
}

class _LockScreenWrapperState extends State<LockScreenWrapper>
    with WidgetsBindingObserver {
  bool _isLocked = false;
  bool _isAuthenticating = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BiometricService.isBiometricEnabled.addListener(_onBiometricSettingChanged);
    // Initial check when wrapper is first created
    _checkBiometricLock();
  }

  @override
  void dispose() {
    BiometricService.isBiometricEnabled.removeListener(
      _onBiometricSettingChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onBiometricSettingChanged() {
    if (!BiometricService.isBiometricEnabled.value && _isLocked) {
      if (mounted) {
        setState(() {
          _isLocked = false;
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isAuthenticating) {
      return; // Prevent loop: ignore lifecycle events triggered by the biometric prompt itself
    }

    if (state == AppLifecycleState.resumed) {
      if (_isLocked && BiometricService.isBiometricEnabled.value) {
        _checkBiometricLock();
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (BiometricService.isBiometricEnabled.value && !_isLocked) {
        setState(() {
          _isLocked = true;
        });
      }
    }
  }

  Future<void> _checkBiometricLock() async {
    if (!BiometricService.isBiometricEnabled.value || _isAuthenticating) return;

    if (mounted) {
      setState(() {
        _isLocked = true;
        _isAuthenticating = true;
      });
    }

    final authenticated = await BiometricService.authenticate(
      localizedReason: 'Unlock App',
    );

    if (mounted) {
      setState(() {
        _isLocked = !authenticated;
      });

      // Delay resetting the authentication flag to swallow the subsequent `resumed`
      // lifecycle event that the OS fires immediately after closing the native biometric prompt.
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) {
          setState(() {
            _isAuthenticating = false;
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_isLocked)
          Positioned.fill(
            child: Container(
              color: Theme.of(context).colorScheme.surface,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_rounded,
                      size: 80,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'App Locked',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 32),
                    if (!_isAuthenticating)
                      ElevatedButton.icon(
                        onPressed: _checkBiometricLock,
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: const Text('Unlock'),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
