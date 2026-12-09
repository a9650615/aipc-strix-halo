#!/bin/sh
set -eu

# Verify the codexbar-gui module structure and imports.

echo "=== CodexBar GUI Module Verification ==="

# Paths below are repo-root relative; anchor at the repo root derived
# from this script's location so `aipc doctor` works from any cwd.
this_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$this_dir/../.." && pwd)
cd "$ROOT"

# Check module directory exists
if [ ! -d "modules/dev-ai-codexbar-gui" ]; then
    echo "ERROR: module directory not found" >&2
    exit 1
fi

# Check required files exist (POSIX sh: no arrays; doctor runs /bin/sh)
check_file() {
    if [ ! -f "$1" ]; then
        echo "ERROR: missing $1" >&2
        exit 1
    fi
}

check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/__init__.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/tray_app.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/usage_panel.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/icon_updater.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/config_dialog.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/server_launcher.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar_gui/webapp.py"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar-gui-web.sh"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/systemd/user/codexbar-gui-web.service"
check_file "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/pyproject.toml"
check_file "modules/dev-ai-codexbar-gui/packages.txt"
check_file "modules/dev-ai-codexbar-gui/post-install.sh"
check_file "modules/dev-ai-codexbar-gui/verify.sh"

echo "✓ All required files present"

# Check packages.txt has PySide6
if ! grep -q "pyside6" "modules/dev-ai-codexbar-gui/packages.txt"; then
    echo "ERROR: packages.txt missing PySide6" >&2
    exit 1
fi
echo "✓ PySide6 dependency declared"

# Check packages.txt has PyYAML (needed by config.py)
if ! grep -q "pyyaml" "modules/dev-ai-codexbar-gui/packages.txt"; then
    echo "ERROR: packages.txt missing PyYAML" >&2
    exit 1
fi
echo "✓ PyYAML dependency declared"

# Check desktop file exists
if [ ! -f "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/codexbar-gui.desktop" ]; then
    echo "ERROR: desktop file missing" >&2
    exit 1
fi
echo "✓ Desktop file present"

# Check autostart directory
if [ ! -d "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui/autostart" ]; then
    echo "ERROR: autostart directory missing" >&2
    exit 1
fi
echo "✓ Autostart directory present"

# Verify Python syntax of all modules
cd "modules/dev-ai-codexbar-gui/files/usr/lib/codexbar-gui"
python3 -m py_compile codexbar_gui/__init__.py
python3 -m py_compile codexbar_gui/tray_app.py
python3 -m py_compile codexbar_gui/usage_panel.py
python3 -m py_compile codexbar_gui/icon_updater.py
python3 -m py_compile codexbar_gui/config_dialog.py
python3 -m py_compile codexbar_gui/server_launcher.py
python3 -m py_compile codexbar_gui/webapp.py
python3 -m py_compile codexbar_gui/upstream.py
cd - > /dev/null
echo "✓ All Python modules compile successfully"

# User unit enabled for login sessions
if [ ! -e "modules/dev-ai-codexbar-gui/files/usr/lib/systemd/user/default.target.wants/codexbar-gui-web.service" ]; then
    echo "ERROR: codexbar-gui-web not in default.target.wants" >&2
    exit 1
fi
echo "✓ codexbar-gui-web enabled for user default.target"

echo ""
echo "dev-ai-codexbar-gui: verification passed"
