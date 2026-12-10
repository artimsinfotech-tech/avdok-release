import 'package:material_ui/material_ui.dart';

/// Tab / Shift+Tab traversal that only ever lands on editable text fields.
///
/// By default Flutter walks *every* focusable widget in reading order, so
/// pressing Tab in a form could jump to buttons, icon buttons, or even the
/// left navigation sidebar. This policy filters the candidates down to text
/// inputs, so Tab moves to the immediate next field (and Shift+Tab to the
/// immediate previous one), still ordered by on-screen reading order so rows
/// of fields are visited left to right, top to bottom.
///
/// Read-only fields (date / dropdown pickers built on a read-only field) are
/// skipped because there is nothing to type into; they stay tappable.
///
/// Installed once in `MaterialApp.builder` (see `lib/main.dart`). Every route,
/// dialog and bottom sheet inherits it through the Navigator.
class TextFieldTraversalPolicy extends ReadingOrderTraversalPolicy {
  TextFieldTraversalPolicy();

  static bool _isTypableField(FocusNode node) {
    // An EditableText attaches its focus node through a Focus widget that sits
    // *inside* it, so the field is found by walking up from the node's context.
    final field = node.context?.findAncestorWidgetOfExactType<EditableText>();
    return field != null && !field.readOnly;
  }

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    // Only drop ordinary focusable widgets that are not text fields. Keep:
    //  - the currently focused node (even a button), so Tab from it still has a
    //    position to move on from;
    //  - focus scopes and nested FocusTraversalGroup nodes (they are
    //    `canRequestFocus: false` / scope nodes): the framework sorts them as
    //    members of their parent group and asserts they are still present.
    final candidates = descendants
        .where(
          (node) =>
              identical(node, currentNode) ||
              node is FocusScopeNode ||
              !node.canRequestFocus ||
              _isTypableField(node),
        )
        .toList();
    return super.sortDescendants(candidates, currentNode);
  }
}
