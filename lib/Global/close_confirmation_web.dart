import 'package:web/web.dart' as web;
import 'dart:js_interop';

/// Registers a `beforeunload` listener on the web so the browser shows its
/// native "Leave site?" confirmation when the user tries to close or reload.
void registerWebCloseConfirmation() {
  web.window.addEventListener(
    'beforeunload',
    ((web.Event event) {
      final beforeUnloadEvent = event as web.BeforeUnloadEvent;
      beforeUnloadEvent.preventDefault();
      beforeUnloadEvent.returnValue = '';
    }).toJS,
  );
}
