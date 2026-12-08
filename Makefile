CXX      := clang++
CC       := clang
AR       ?= ar
ODIN     ?= odin
PYTHON   ?= python3

IMGUI_DIR    := cimgui/imgui
BUILD_DIR    := build/cimgui
BINDINGS_DIR := bindings/cimgui

IMAGE_DECODE_DIR   := image_decode
IMAGE_DECODE_BUILD := $(IMAGE_DECODE_DIR)/build
IMAGE_DECODE_LIB   := $(IMAGE_DECODE_DIR)/libimage_decode.a

CXXFLAGS := -std=c++11 -O2 -fno-exceptions -fno-rtti -fPIC \
            -I$(IMGUI_DIR) \
            -DIMGUI_DISABLE_OBSOLETE_FUNCTIONS=1 \
            -DIMGUI_USER_CONFIG='"../cimconfig.h"'

CFLAGS := -O2 -fPIC

CIMGUI_SRCS := cimgui/cimgui.cpp \
               $(IMGUI_DIR)/imgui.cpp \
               $(IMGUI_DIR)/imgui_draw.cpp \
               $(IMGUI_DIR)/imgui_demo.cpp \
               $(IMGUI_DIR)/imgui_tables.cpp \
               $(IMGUI_DIR)/imgui_widgets.cpp

CIMGUI_OBJS := $(BUILD_DIR)/cimgui.o \
               $(patsubst $(IMGUI_DIR)/%.cpp,$(BUILD_DIR)/%.o,$(filter $(IMGUI_DIR)/%.cpp,$(CIMGUI_SRCS)))

LIB      := $(BINDINGS_DIR)/libcimgui.a
DEMO     := bin/imgui_raylib_demo

.PHONY: all demo run clean bindings verify deps

all: demo

demo: $(DEMO)

$(LIB): $(CIMGUI_OBJS)
	@rm -f $@
	$(AR) rcs $@ $(CIMGUI_OBJS)

$(BUILD_DIR)/%.o: cimgui/%.cpp
	@mkdir -p $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(BUILD_DIR)/%.o: $(IMGUI_DIR)/%.cpp
	@mkdir -p $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(IMAGE_DECODE_LIB): $(IMAGE_DECODE_BUILD)/image_decode.o
	@rm -f $@
	$(AR) rcs $@ $<

$(IMAGE_DECODE_BUILD)/image_decode.o: $(IMAGE_DECODE_DIR)/image_decode.c $(IMAGE_DECODE_DIR)/stb_image.h
	@mkdir -p $(IMAGE_DECODE_BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(DEMO): main.odin $(BINDINGS_DIR)/cimgui.odin $(BINDINGS_DIR)/cimgui_helpers.odin \
         imgui_raylib/imgui_raylib.odin $(LIB) $(IMAGE_DECODE_LIB)
	@mkdir -p bin
	$(ODIN) build . -out:$@

run: $(DEMO)
	@if [ -n "$(IMAGE)" ]; then ./$(DEMO) "$(IMAGE)"; else ./$(DEMO); fi

bindings:
	$(PYTHON) tools/gen_bindings.py

verify: $(LIB) $(IMAGE_DECODE_LIB)
	$(PYTHON) tools/verify_layout.py
	$(ODIN) check $(BINDINGS_DIR) -no-entry-point
	$(ODIN) check imgui_raylib -no-entry-point
	$(ODIN) check .

deps:
	git submodule update --init --recursive

clean:
	rm -rf $(BUILD_DIR) $(LIB) bin imgui.ini $(IMAGE_DECODE_BUILD) $(IMAGE_DECODE_LIB)
