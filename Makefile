# Hykl build: C17 core (VFS, kqueue watcher, operations and archive VFS),
# Objective-C/ARC AppKit UI,
# native CLI test/benchmark. Produces a universal (arm64 + x86_64) ad-hoc
# signed build/Hykl.app and a native build/hykl-test.

APP_NAME := Hykl
APP_BUNDLE := build/$(APP_NAME).app
CONTENTS_DIR := $(APP_BUNDLE)/Contents
MACOS_BIN := $(CONTENTS_DIR)/MacOS/$(APP_NAME)
PLIST_DEST := $(CONTENTS_DIR)/Info.plist
SIGN_STAMP := build/.codesign.stamp

CC := clang
LIPO := lipo
CODESIGN := codesign

MACOS_MIN := 12.0

CFLAGS := -std=c17 -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=$(MACOS_MIN) -Isrc/core
OBJCFLAGS := -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=$(MACOS_MIN) -Isrc/core -Isrc/ui
LDFLAGS := -mmacosx-version-min=$(MACOS_MIN) -framework AppKit -framework Foundation -framework Quartz -framework CoreServices

.PHONY: all run test clean
.DEFAULT_GOAL := all

all: $(SIGN_STAMP)

# ---- arm64 ---------------------------------------------------------------

build/arm64/vfs.o: src/core/vfs.c src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/watcher.o: src/core/watcher.c src/core/watcher.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/ops.o: src/core/ops.c src/core/ops.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/power.o: src/core/power.c src/core/power.h src/core/ops.h src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/archive.o: src/core/archive.c src/core/archive.h src/core/ops.h src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/PaneViewController.o: src/ui/PaneViewController.m src/ui/PaneViewController.h src/ui/FileOpsController.h src/ui/PaneAppearance.h src/ui/FileIconProvider.h src/ui/ThemeManager.h src/core/power.h src/core/archive.h src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/FileOpsController.o: src/ui/FileOpsController.m src/ui/FileOpsController.h src/core/ops.h src/core/archive.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/SearchController.o: src/ui/SearchController.m src/ui/SearchController.h src/core/power.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/BatchRenameController.o: src/ui/BatchRenameController.m src/ui/BatchRenameController.h src/core/power.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/ThemeManager.o: src/ui/ThemeManager.m src/ui/ThemeManager.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/PinnedBarView.o: src/ui/PinnedBarView.m src/ui/PinnedBarView.h src/ui/ThemeManager.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/TransferPickerController.o: src/ui/TransferPickerController.m src/ui/TransferPickerController.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/SettingsController.o: src/ui/SettingsController.m src/ui/SettingsController.h src/ui/ThemeManager.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/PaneAppearance.o: src/ui/PaneAppearance.m src/ui/PaneAppearance.h src/ui/ThemeManager.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/FileIconProvider.o: src/ui/FileIconProvider.m src/ui/FileIconProvider.h src/ui/ThemeManager.h src/core/archive.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/HyklWindow.o: src/ui/HyklWindow.m src/ui/HyklWindow.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/main.o: src/ui/main.m src/ui/PaneViewController.h src/ui/FileOpsController.h src/ui/SearchController.h src/ui/BatchRenameController.h src/ui/PinnedBarView.h src/ui/SettingsController.h src/ui/TransferPickerController.h src/ui/HyklWindow.h src/ui/ThemeManager.h src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/Hykl: build/arm64/vfs.o build/arm64/watcher.o build/arm64/ops.o build/arm64/power.o build/arm64/archive.o build/arm64/PaneViewController.o build/arm64/FileOpsController.o build/arm64/SearchController.o build/arm64/BatchRenameController.o build/arm64/ThemeManager.o build/arm64/PinnedBarView.o build/arm64/TransferPickerController.o build/arm64/SettingsController.o build/arm64/PaneAppearance.o build/arm64/FileIconProvider.o build/arm64/HyklWindow.o build/arm64/main.o
	$(CC) -arch arm64 $(LDFLAGS) $^ -o $@

# ---- x86_64 --------------------------------------------------------------

build/x86_64/vfs.o: src/core/vfs.c src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/watcher.o: src/core/watcher.c src/core/watcher.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/ops.o: src/core/ops.c src/core/ops.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/power.o: src/core/power.c src/core/power.h src/core/ops.h src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/archive.o: src/core/archive.c src/core/archive.h src/core/ops.h src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/PaneViewController.o: src/ui/PaneViewController.m src/ui/PaneViewController.h src/ui/FileOpsController.h src/ui/PaneAppearance.h src/ui/FileIconProvider.h src/ui/ThemeManager.h src/core/power.h src/core/archive.h src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/FileOpsController.o: src/ui/FileOpsController.m src/ui/FileOpsController.h src/core/ops.h src/core/archive.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/SearchController.o: src/ui/SearchController.m src/ui/SearchController.h src/core/power.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/BatchRenameController.o: src/ui/BatchRenameController.m src/ui/BatchRenameController.h src/core/power.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/ThemeManager.o: src/ui/ThemeManager.m src/ui/ThemeManager.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/PinnedBarView.o: src/ui/PinnedBarView.m src/ui/PinnedBarView.h src/ui/ThemeManager.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/TransferPickerController.o: src/ui/TransferPickerController.m src/ui/TransferPickerController.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/SettingsController.o: src/ui/SettingsController.m src/ui/SettingsController.h src/ui/ThemeManager.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/PaneAppearance.o: src/ui/PaneAppearance.m src/ui/PaneAppearance.h src/ui/ThemeManager.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/FileIconProvider.o: src/ui/FileIconProvider.m src/ui/FileIconProvider.h src/ui/ThemeManager.h src/core/archive.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/HyklWindow.o: src/ui/HyklWindow.m src/ui/HyklWindow.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/main.o: src/ui/main.m src/ui/PaneViewController.h src/ui/FileOpsController.h src/ui/SearchController.h src/ui/BatchRenameController.h src/ui/PinnedBarView.h src/ui/SettingsController.h src/ui/TransferPickerController.h src/ui/HyklWindow.h src/ui/ThemeManager.h src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/Hykl: build/x86_64/vfs.o build/x86_64/watcher.o build/x86_64/ops.o build/x86_64/power.o build/x86_64/archive.o build/x86_64/PaneViewController.o build/x86_64/FileOpsController.o build/x86_64/SearchController.o build/x86_64/BatchRenameController.o build/x86_64/ThemeManager.o build/x86_64/PinnedBarView.o build/x86_64/TransferPickerController.o build/x86_64/SettingsController.o build/x86_64/PaneAppearance.o build/x86_64/FileIconProvider.o build/x86_64/HyklWindow.o build/x86_64/main.o
	$(CC) -arch x86_64 $(LDFLAGS) $^ -o $@

# ---- Universal bundle ----------------------------------------------------

$(MACOS_BIN): build/arm64/Hykl build/x86_64/Hykl | $(CONTENTS_DIR)/MacOS
	$(LIPO) -create build/arm64/Hykl build/x86_64/Hykl -output $@

$(PLIST_DEST): resources/Info.plist | $(CONTENTS_DIR)
	cp $< $@

build/arm64 build/x86_64 build $(CONTENTS_DIR) $(CONTENTS_DIR)/MacOS:
	mkdir -p $@

# Ad-hoc sign after every change of the binary or Info.plist.
$(SIGN_STAMP): $(MACOS_BIN) $(PLIST_DEST)
	$(CODESIGN) --force --deep --sign - $(APP_BUNDLE)
	touch $@

# ---- CLI test / benchmark (native architecture) --------------------------

build/hykl-test: src/core/bench_main.c src/core/vfs.c src/core/watcher.c src/core/ops.c src/core/power.c src/core/archive.c \
                     src/core/vfs.h src/core/watcher.h src/core/ops.h src/core/power.h src/core/archive.h | build
	$(CC) $(CFLAGS) src/core/bench_main.c src/core/vfs.c src/core/watcher.c src/core/ops.c src/core/power.c src/core/archive.c -o $@

test: build/hykl-test
	./build/hykl-test selftest
	./build/hykl-test bench /usr/bin

run: all
	open $(APP_BUNDLE)

clean:
	rm -rf build
