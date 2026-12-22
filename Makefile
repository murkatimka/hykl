# Funcler — Stage 0 build (C17 core + Objective-C/ARC AppKit UI).
# Produces a universal (arm64 + x86_64) ad-hoc signed build/Funcler.app.

APP_NAME := Funcler
APP_BUNDLE := build/$(APP_NAME).app
CONTENTS_DIR := $(APP_BUNDLE)/Contents
MACOS_BIN := $(CONTENTS_DIR)/MacOS/$(APP_NAME)
PLIST_DEST := $(CONTENTS_DIR)/Info.plist
SIGN_STAMP := build/.codesign.stamp

CC := clang
LIPO := lipo
CODESIGN := codesign

MACOS_MIN := 12.0
ARCHS := arm64 x86_64

CFLAGS := -std=c17 -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=$(MACOS_MIN) -Isrc/core
OBJCFLAGS := -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=$(MACOS_MIN) -Isrc/core
LDFLAGS := -mmacosx-version-min=$(MACOS_MIN) -framework AppKit -framework Foundation

.PHONY: all run clean
.DEFAULT_GOAL := all

all: $(SIGN_STAMP)

# ---- arm64 ---------------------------------------------------------------

build/arm64/vfs.o: src/core/vfs.c src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(CFLAGS) -c $< -o $@

build/arm64/main.o: src/ui/main.m src/core/vfs.h | build/arm64
	$(CC) -arch arm64 $(OBJCFLAGS) -c $< -o $@

build/arm64/Funcler: build/arm64/vfs.o build/arm64/main.o
	$(CC) -arch arm64 $(LDFLAGS) $^ -o $@

# ---- x86_64 --------------------------------------------------------------

build/x86_64/vfs.o: src/core/vfs.c src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(CFLAGS) -c $< -o $@

build/x86_64/main.o: src/ui/main.m src/core/vfs.h | build/x86_64
	$(CC) -arch x86_64 $(OBJCFLAGS) -c $< -o $@

build/x86_64/Funcler: build/x86_64/vfs.o build/x86_64/main.o
	$(CC) -arch x86_64 $(LDFLAGS) $^ -o $@

# ---- Universal bundle ----------------------------------------------------

$(MACOS_BIN): build/arm64/Funcler build/x86_64/Funcler | $(CONTENTS_DIR)/MacOS
	$(LIPO) -create build/arm64/Funcler build/x86_64/Funcler -output $@

$(PLIST_DEST): resources/Info.plist | $(CONTENTS_DIR)
	cp $< $@

build/arm64 build/x86_64 $(CONTENTS_DIR) $(CONTENTS_DIR)/MacOS:
	mkdir -p $@

# Ad-hoc sign after every change of the binary or Info.plist.
$(SIGN_STAMP): $(MACOS_BIN) $(PLIST_DEST)
	$(CODESIGN) --force --deep --sign - $(APP_BUNDLE)
	touch $@

run: all
	open $(APP_BUNDLE)

clean:
	rm -rf build
