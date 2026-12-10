#!/bin/bash
# Regenerate Drift database code after schema changes

set -e

echo "Regenerating Drift code..."
flutter pub run build_runner build --delete-conflicting-outputs

echo ""
echo "Running analyzer..."
flutter analyze

echo ""
echo "Done! Check for any remaining errors above."
