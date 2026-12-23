# Hykl build: C17 core (VFS, kqueue watcher, operations, archive VFS),
# Objective-C/ARC AppKit UI, native CLI test/benchmark.
# Produces universal (arm64 + x86_64) ad-hoc signed build/Hykl.app
# and native build/hykl-test.

APP_NAME     := Hykl
APP_VERSION  := 1.0.0
APP_BUNDLE   := build/$(APP_NAME).app
CONTENTS_DIR := $(APP_BUNDLE)/Contents
MACOS_BIN    := $(CONTENTS_DIR)/MacOS/$(APP_NAME)
PLIST_DEST   := $(CONTENTS_DIR)/Info.plist
RESOURCES_DIR:= $(CONTENTS_DIR)/Resources
APP_ICON     := resources/AppIcon.icns
ICON_DEST    := $(RESOURCES_DIR)/AppIcon.icns
SIGN_STAMP   := build/.codesign.stamp
RELEASE_ZIP  := build/$(APP_NAME)-$(APP_VERSION)-universal.zip
TEST_BIN     := build/hykl-test

CC       := clang
LIPO     := lipo
CODESIGN := codesign

MACOS_MIN := 12.0
ARCHS     := arm64 x86_64

COMMON_WARN  := -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=$(MACOS_MIN)
DEPFLAGS     := -MMD -MP
CFLAGS       := -std=c17 -O2 $(COMMON_WARN) -Isrc/core
OBJCFLAGS    := -fobjc-arc -O2 $(COMMON_WARN) -Isrc/core -Isrc/ui
LDFLAGS      := -mmacosx-version-min=$(MACOS_MIN) -framework AppKit -framework Foundation -framework Quartz -framework CoreServices
TEST_LDFLAGS := -mmacosx-version-min=$(MACOS_MIN)

CORE_ALL_SRCS := $(sort $(wildcard src/core/*.c))
CORE_SRCS     := $(filter-out src/core/bench_main.c,$(CORE_ALL_SRCS))
# UI_SRCS includes KeybindingsManager.m, ShortcutsOverlayView.m and
# ThemeManager.m via the wildcard for both architectures.
UI_SRCS       := $(sort $(wildcard src/ui/*.m))

TEST_OBJS := $(patsubst src/core/%.c,build/test/%.o,$(CORE_ALL_SRCS))
ALL_DEPS  := $(TEST_OBJS:.o=.d)
ARCH_BINS :=

.PHONY: all run test selftest clean install release
.DEFAULT_GOAL := all

all: $(SIGN_STAMP)

define ARCH_RULES
$(1)_CORE_OBJS := $$(patsubst src/core/%.c,build/$(1)/core/%.o,$$(CORE_SRCS))
$(1)_UI_OBJS   := $$(patsubst src/ui/%.m,build/$(1)/ui/%.o,$$(UI_SRCS))
$(1)_OBJS      := $$($(1)_CORE_OBJS) $$($(1)_UI_OBJS)
$(1)_BIN       := build/$(1)/$(APP_NAME)

ARCH_BINS += $$($(1)_BIN)
ALL_DEPS  += $$($(1)_OBJS:.o=.d)

build/$(1)/core/%.o: src/core/%.c
	@mkdir -p $$(@D)
	$$(CC) -arch $(1) $$(CFLAGS) $$(DEPFLAGS) -c $$< -o $$@

build/$(1)/ui/%.o: src/ui/%.m
	@mkdir -p $$(@D)
	$$(CC) -arch $(1) $$(OBJCFLAGS) $$(DEPFLAGS) -c $$< -o $$@

build/$(1)/ui/ThemeManager.o: src/ui/ThemeManager.h
build/$(1)/ui/KeybindingsManager.o: src/ui/KeybindingsManager.h
build/$(1)/ui/ShortcutsOverlayView.o: src/ui/ShortcutsOverlayView.h src/ui/KeybindingsManager.h

$$($(1)_BIN): $$($(1)_OBJS)
	@mkdir -p $$(@D)
	$$(CC) -arch $(1) $$(LDFLAGS) $$^ -o $$@
endef

$(foreach arch,$(ARCHS),$(eval $(call ARCH_RULES,$(arch))))

$(MACOS_BIN): $(ARCH_BINS) | $(CONTENTS_DIR)/MacOS
	$(LIPO) -create $^ -output $@

$(PLIST_DEST): resources/Info.plist | $(CONTENTS_DIR)
	cp $< $@

$(ICON_DEST): $(APP_ICON) | $(RESOURCES_DIR)
	cp $< $@

$(CONTENTS_DIR) $(CONTENTS_DIR)/MacOS $(RESOURCES_DIR):
	mkdir -p $@

$(SIGN_STAMP): $(MACOS_BIN) $(PLIST_DEST) $(ICON_DEST)
	$(CODESIGN) --force --deep --sign - $(APP_BUNDLE)
	touch $@

build/test/%.o: src/core/%.c
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(DEPFLAGS) -c $< -o $@

$(TEST_BIN): $(TEST_OBJS)
	@mkdir -p $(@D)
	$(CC) $(TEST_LDFLAGS) $^ -o $@

selftest: $(TEST_BIN)
	./$(TEST_BIN) selftest

test: $(TEST_BIN)
	./$(TEST_BIN) selftest
	./$(TEST_BIN) bench /usr/bin

run: all
	open $(APP_BUNDLE)

install: all
	$(CODESIGN) --force --deep --sign - $(APP_BUNDLE)
	rm -rf /Applications/$(APP_NAME).app
	ditto $(APP_BUNDLE) /Applications/$(APP_NAME).app

release: all
	$(CODESIGN) --force --deep --sign - $(APP_BUNDLE)
	ditto -c -k --sequesterRsrc --keepParent $(APP_BUNDLE) $(RELEASE_ZIP)

clean:
	rm -rf build

-include $(ALL_DEPS)
