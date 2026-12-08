# Dear ImGui（cimgui）Odin 绑定 + raylib 后端

为 [`cimgui`](cimgui) 生成 Odin 绑定，并用 Odin 自带的 `vendor:raylib`
（输入 / 窗口）和 `vendor:raylib/rlgl`（渲染）实现后端。
[`main.odin`](main.odin) 是一个使用这些绑定的图片查看器：通过 stb_image
解码外部图片、用 raylib 上传纹理，再交给 Dear ImGui 显示在窗口中，并提供
胶片动态范围输入和 A/B 两点吸色工具。

![viewer](docs/viewer.png)

## 目录结构

```
.
├── cimgui/                     # git submodule：cimgui @ 1.93dock
│   ├── cimgui.h / cimgui.cpp   # cimgui 生成的 C API（Dear ImGui 1.93.0）
│   ├── cimconfig.h             # 上游的 IMGUI_USER_CONFIG
│   ├── imgui/                  # 嵌套 submodule：Dear ImGui 1.93.0
│   └── generator/output/       # cimgui 自带的 binding 元数据（JSON）
├── bindings/cimgui/            # Odin 绑定包（package cimgui）
│   ├── cimgui.odin             # 生成的 Odin 绑定（680 个函数）
│   ├── cimgui_helpers.odin     # 手写便利函数：text / textf / vec2 / texture_ref …
│   └── libcimgui.a             # `make` 编译出的静态库（git 忽略）
├── build/cimgui/               # C++ 目标文件（git 忽略）
├── imgui_raylib/               # 纯 Odin 后端（raylib + rlgl）
├── image_decode/               # 隔离的 stb_image 解码器（PNG/JPG/…）
│   ├── image_decode.c          # STB_IMAGE_STATIC 包装，避免和 raylib 符号冲突
│   ├── image_decode.odin       # Odin 绑定
│   └── stb_image.h             # vendored stb_image v2.34（public domain/MIT）
├── main.odin                   # 图片查看器：加载外部图片并显示
├── tools/
│   ├── gen_bindings.py         # 绑定生成器
│   └── verify_layout.py        # C / Odin 结构体内存布局对比
├── docs/
│   ├── viewer.png              # 查看器截图（含两点吸色结果）
│   ├── sample.png              # 启动时默认加载的测试图
│   └── screenshot.png          # 旧版最小示例截图
└── Makefile
```

## 环境要求

* Odin `dev-2026-10`（或较新的版本），自带 `vendor:raylib`。
* `clang` / `clang++`、`make`（clang 用于编译 image_decode 的 C 包装）。
* Git（首次克隆 / 初始化 cimgui 子模块时需要）。
* Python 3（仅在重新生成绑定 / 做布局校验时需要）。

## 构建与运行

```bash
make deps                         # 初始化 cimgui 子模块（= git submodule update --init --recursive）
make                              # 编译 cimgui 静态库 + Odin 查看器
make run                          # 运行；默认加载 docs/sample.png
make run IMAGE=~/Pictures/a.jpg   # 运行时直接打开一张图片
make verify                       # 对比 C/Odin 结构体布局，并对绑定、后端和查看器做类型检查
make bindings                     # 从 cimgui 的 JSON 元数据重新生成 bindings/cimgui/cimgui.odin
```

首次克隆请用 `git clone --recurse-submodules <repo-url>`；已经克隆过的仓库先执行
`make deps`（或 `git submodule update --init --recursive`）再构建。

也可以绕过 make 直接传路径：

```bash
./bin/imgui_raylib_demo /path/to/photo.png
```

`make` 会先编译 `cimgui/cimgui.cpp` 与 `cimgui/imgui/*.cpp`，产出
`bindings/cimgui/libcimgui.a`；同时编译 `image_decode/image_decode.c`，产出
`image_decode/libimage_decode.a`。随后执行：

```bash
odin build . -out:bin/imgui_raylib_demo
```

## 依赖：cimgui 子模块

cimgui 通过 Git submodule 引入，仓库里不再直接拷贝上游源码：

* `cimgui/`：cimgui，固定在上游 tag **`1.93dock`**（commit `2a6a93f`）；
* `cimgui/imgui/`：嵌套子模块 Dear ImGui，由 cimgui 固定为 commit `6d32174`
  （`IMGUI_VERSION "1.93.0"`）。

```bash
git clone --recurse-submodules <repo-url>   # 新克隆
git submodule update --init --recursive     # 已有仓库（等同 make deps）
```

升级 cimgui：

```bash
git -C cimgui fetch --tags
git -C cimgui checkout --detach <new-tag>
git -C cimgui submodule update --init       # 跟随新 tag 固定的 imgui
make bindings && make verify                # 重新生成绑定并校验布局
git add cimgui bindings/cimgui/cimgui.odin
git commit -m "deps: bump cimgui to <new-tag>"
```

不要在 `cimgui/` 里直接改文件：子模块工作区的改动不属于本仓库。

## 图片查看器

[`main.odin`](main.odin) 支持三种加载方式：命令行路径、工具栏中的路径输入框
（回车或 `Load` 按钮），以及把图片文件拖放到窗口。加载后可以：

* 滚轮以鼠标位置为中心缩放（2% – 3200%）；
* 按住左键或中键拖动平移；
* 双击画布重新适应窗口；
* 用 `Fit` / `1:1` 重置视图，用 `Bilinear filter` 切换最近邻 / 双线性采样；
* 用 `Rotate L` / `Rotate R` 以 90° 步进旋转画面；
* 在 `Film dynamic range (EV)` 中输入胶片动态范围的整数 EV（默认 9）；
* 用 `Pick A` / `Pick B` 进入吸色模式，然后在图片上点击取样。取到的颜色会
  显示为色块、`#RRGGBB`、RGB 分量、像素坐标，以及灰度值、Rec.709 IRE 和
  线性亮度；两点都取好后还会用独立的只读控件显示线性光比、EV、`Power(2, EV)`
  对应的光比，以及占胶片范围的比例。图片上也会画出对应的 A/B 标记。
  右键或 `Cancel` 取消，`Clear samples` 清空两个采样。

图片默认由 [image_decode](image_decode) 中隔离的 stb_image 解码，支持
PNG、JPG/JPEG、BMP、TGA、GIF（首帧）、PSD、HDR、PNM 等常见格式；stb 不
支持的格式再回退到 `raylib.LoadImage()`。不带参数运行时，如果当前目录存在
`docs/sample.png` 就会自动加载它；否则显示“拖放或输入路径”的空状态。

> 注意：解码器目前不读取 EXIF Orientation。手机拍摄的 JPG 如果依赖 EXIF
> 标记来旋转，显示方向可能和系统相册不同；可以用 `Rotate L` / `Rotate R`
> 手动校正。

### 从文件到 ImGui 纹理

Dear ImGui 本身不解码图片，它只接收渲染器使用的**纹理 ID**。因此流程是：

1. `image_decode.load_rgba()`（stb_image）把文件解码成 RGBA 像素
   （`raylib.LoadImage()` 作为回退）；
2. `raylib.LoadTextureFromImage()` 上传到 GPU，`Texture2D.id` 就是 OpenGL
   纹理名；
3. 把 `texture.id` 包装成 `ImTextureRef`，交给 `ImDrawList_AddImage()`（或
   `igImage()`）。

核心代码：

```odin
cpath := strings.clone_to_cstring(path, context.temp_allocator)
width, height: c.int
pixels := image_decode.load_rgba(cpath, &width, &height)
if pixels == nil {
    // 失败路径：回退到 raylib.LoadImage() 或报错
}

image := raylib.Image {
    data = rawptr(pixels),
    width = width,
    height = height,
    mipmaps = 1,
    format = .UNCOMPRESSED_R8G8B8A8,
}
// 需要吸色时：把 image 留在 Viewer 里，见下文；不需要时用
// image_decode.free_pixels() 释放像素。

texture := raylib.LoadTextureFromImage(image)
raylib.SetTextureWrap(texture, .CLAMP)
raylib.SetTextureFilter(texture, .BILINEAR)

tex_ref := imgui.texture_ref(imgui.ImTextureID(texture.id))
imgui.ImDrawList_AddImage(
    draw_list, tex_ref, p_min, p_max,
    imgui.vec2(0, 0), imgui.vec2(1, 1),
    imgui.color_u32(255, 255, 255, 255),
)
```

`texture_ref` 是 [`cimgui_helpers.odin`](bindings/cimgui/cimgui_helpers.odin) 里新加的
小辅助函数。Dear ImGui 1.93 的 `ImTextureRef` 有两个私有字段
（`_TexData` / `_TexID`），包外不能直接构造，所以由同包的辅助函数把裸纹理
ID 填进去。

### 为什么要 image_decode？

本项目链接的是系统里的 raylib 预编译库，它不一定启用全部解码器。当前机器上
的 Homebrew raylib 6.2 只编入了 PNG：`raylib.LoadImage("photo.jpg")` 会直接
打印 `Data format not supported`，所以仅靠 raylib 只能导入 PNG。

不能直接同时链接 Odin 的 `vendor:stb/image`：它导出的 `stbi_*` 全局符号和
`libraylib.a` 内部自带的 stb_image 重叠，会报大量 duplicate symbol。
[`image_decode/image_decode.c`](image_decode/image_decode.c) 用
`STB_IMAGE_STATIC` 把 stb 符号限制在该编译单元内，只导出
`image_decode_load_rgba` / `image_decode_free_pixels` 几个唯一名字，因此可以
和 raylib 共存；JPG 也就能正常导入了。

注意：

* 必须在 `raylib.InitWindow()` 之后创建纹理；本示例在窗口关闭前用 `defer`
  卸载纹理，保证销毁时 GL 上下文仍然有效。
* ImGui 不拥有应用传入的纹理，后端不会替你 `UnloadTexture()`。
* `igImage()` 会把图片放在当前光标处；需要任意位置、裁剪或缩放时用
  `ImDrawList_AddImage()`，查看器就是手动计算画布中心、缩放和平移后再画的。
  90° 显示旋转使用 `ImDrawList_AddImageQuad()`，只改变四个角的 UV，不会复制、
  重传或修改原始像素。
* 窗口与帧循环不变：`imgui_raylib.new_frame()` / `render()` 必须在
  `raylib.BeginDrawing()` / `raylib.EndDrawing()` 之间调用；`text()` /
  `textf()` 使用 `context.temp_allocator`，所以每帧末尾释放一次临时分配器。

### 显示旋转

工具栏的 `Rotate L` / `Rotate R` 每次把显示方向旋转 90°。旋转是纯显示操作：

* 原始 CPU 像素、纹理和采样坐标都不变；
* A/B 标记按旋转后的 UV 跟随图像移动；
* 颜色、Rec.709 IRE、线性亮度和光比都不受影响；
* 点击吸色时，屏幕坐标会经过逆旋转映射回原图像素坐标；
* 换图时旋转角度重置为 0°。

Fit 会自动按旋转后的宽高重新计算，所以竖图和横图都能正确适应画布。

### 胶片动态范围与两点吸色

`Viewer.film_dynamic_range` 保存整数 EV，由工具栏的 `InputInt` 编辑，负数会
被夹到 0。它表示整幅画面纯黑到纯白的 EV 总范围，并用于计算两点跨度占该
范围的比例。

吸色不读取屏幕像素，而是读取应用保留的 CPU 图像：

```odin
// Viewer 同时持有 texture 和 cpu_image
v.cpu_image = image   // 解码后的像素保留在 Viewer 中，供取样使用

x := i32((mouse.x - p_min.x) / scale)
y := i32((mouse.y - p_min.y) / scale)
color := raylib.GetImageColor(v.cpu_image, x, y)
```

这样即使画布放大、缩小或开启双线性过滤，取到的仍是原图像素值。代价是图片
会在 CPU 内存里再保留一份；如果只需要显示、不需要吸色，可以在
`load_image()` 里创建纹理后立即释放像素（stb 用
`image_decode.free_pixels()`，raylib 回退路径用 `raylib.UnloadImage()`）。

画布点击会先按当前 `p_min` 和 `scale` 把屏幕坐标换算成图像像素坐标，再做
边界检查；采样点以 `(x, y)` 和 `raylib.Color` 存进 `Sample`，绘制时按同一套
变换画回屏幕，所以缩放、平移后标记仍然准确。

### 灰度、709 IRE 与线性亮度

每个采样点先按 Rec.709 的亮度权重（作用于 gamma 编码的 R′G′B′）计算灰度
信号，也就是 709 IRE（0–1，1.0 = 100 IRE）：

```text
Y′ = 0.2126·R′ + 0.7152·G′ + 0.0722·B′
```

然后把 Y′ 当作 Rec.709 信号电平，套用 Rec.709 OETF 的逆函数得到线性亮度：

```text
L = Y′ / 4.5                              (Y′ < 0.081)
L = ((Y′ + 0.099) / 1.099) ^ (1 / 0.45)   (Y′ ≥ 0.081)
```

例如：

* `709 IRE 0.700` → `linear 0.4924`（约 0.49）
* `709 IRE 0.420` → `linear 0.1888`（约 0.19）

界面中显示为 `Rec.709 gray 79/255 IRE 0.311 (31.1%) -> linear 0.112`：
`gray` 是 8 位灰度，`IRE` 是 0–1 归一化值及百分比，`linear` 是相对线性
亮度。注意这里是先算灰度信号再做逆 OETF，而不是逐通道线性化后再求亮度；
这样才与 709 IRE 的显示值对应。

### 光比、EV 与胶片动态范围

两个采样点都有颜色后，工具栏会用四个独立的只读输入控件显示结果，而不是一行
标签：

| 控件 | 含义 |
| --- | --- |
| `Light ratio (B is brighter)` | 两点的线性光比 `max(L_A, L_B) / min(L_A, L_B)` |
| `EV` | 该光比对应的动态范围：`log2(light ratio)` |
| `Power(2, EV)` | 由 EV 反算出的光比：`2^EV` |
| `Film range used` | 两点 EV 占胶片 EV 总范围的比例 |

光比用两点的**线性亮度**计算，而不是 IRE 值：

```text
light ratio = max(L_A, L_B) / min(L_A, L_B)
EV          = log2(light ratio)
2^EV        = light ratio
```

因此 `Power(2, EV)` 会和测量的 `Light ratio` 数值一致；单独显示它是为了把
“EV → 光比”的换算直接呈现出来。例如：

* `3 EV` → `2^3 = 8:1`
* `4 EV` → `2^4 = 16:1`
* 样例中 `2.97 EV` → `2^2.97 ≈ 7.83:1`

界面会把输入框中的胶片动态范围当作**整幅画面从纯黑到纯白的 EV 总范围**。
例如输入 `9`，两点跨度 `2.97 EV` 占这个总范围的 `2.97 / 9 ≈ 33.0%`。输入
0 EV 时比例控件显示 `n/a`。

每个值都是 read-only `InputText` 控件，可以选中和复制；计算使用未四舍五入
的线性亮度，光比和 EV 保留两位小数，占比保留一位小数。暗点线性亮度为 0 时
显示 `inf`，两点都是纯黑时显示 `n/a`。

### 帧循环骨架

去掉查看器逻辑后，最小循环如下：

```odin
raylib.InitWindow(960, 640, "Dear ImGui + raylib (Odin)")
defer raylib.CloseWindow()

imgui_raylib.init()
defer imgui_raylib.shutdown()
imgui.get_io().IniFilename = nil

for !raylib.WindowShouldClose() {
    raylib.BeginDrawing()
    imgui_raylib.new_frame()

    if imgui.igBegin("Hello", nil, imgui.ImGuiWindowFlags_None) {
        imgui.text("Hello from Dear ImGui!")
    }
    imgui.igEnd()

    imgui_raylib.render()
    raylib.EndDrawing()
    free_all(context.temp_allocator)
}
```

## 绑定设计

### 生成方式

[`tools/gen_bindings.py`](tools/gen_bindings.py) 读取 cimgui 生成器输出的：

* `definitions.json`：函数签名、默认参数、重载信息；
* `structs_and_enums.json`：结构体字段、枚举常量及数值；
* `typedefs_dict.json`：typedef / 回调类型；
* `cimgui.h`：位域宽度（JSON 中没有记录）。

然后直接生成 `bindings/cimgui/cimgui.odin`，文件头标注 `DO NOT EDIT`。

生成结果：

* **680 个函数**：只包含 `imgui.h` 的公开 API；跳过
  * `imgui_internal.h` 的内部 API（约 890 个）；
  * C++ 模板函数（`ImVector<T>` / `ImSmallStack<T>` 方法）；
  * C 可变参数函数（`igText(fmt, ...)` 等）——改用
    [`cimgui_helpers.odin`](bindings/cimgui/cimgui_helpers.odin) 里的 `text` / `textf`；
  * `IMGUI_ENABLE_FREETYPE` 条件编译的函数（静态库未启用 FreeType）。
* **43 个结构体 + 24 个 `ImVector<T>` 实例**；
* **42 个公开枚举**，类型生成为 `distinct i32`，常量带类型：

  ```odin
  ImGuiWindowFlags :: distinct i32
  ImGuiWindowFlags_NoTitleBar :: ImGuiWindowFlags(1)
  ```

  这样 `|` / `&` / `|=` 仍可用，同时避免把 `ImGuiCol` 误传给
  `ImGuiWindowFlags`。

### 结构体布局

* 字段顺序、数组长度、指针类型与 C 完全一致。
* `ImFontGlyph` 的四个 C 位域（`Colored/Visible/SourceIdx/Codepoint`）
  用 Odin 的 `bit_field` 表示，并通过 `using` 提升字段名。
* `ImGuiStoragePair` 的匿名 union 用 `struct #raw_union` + `using` 表示。
* 布局由 [`tools/verify_layout.py`](tools/verify_layout.py) 自动校验：
  生成等价的 C / Odin 程序，逐字段比较 `sizeof` / `alignof` / `offsetof`。

当前校验结果：

```
layout OK: 67 structs, 537 fields compared
```

### 命名

函数、类型、枚举常量、结构体字段名保持 cimgui 原样，便于对照 C 示例
（`igBegin`、`ImGuiIO`、`ImGuiCol_Text`、`io.BackendFlags`）。只有以下
小改动：

* C 的 `_c` 后缀类型（`ImVec2_c`、`ImTextureRef_c` 等）折叠为
  `ImVec2`、`ImTextureRef`（C 中它们本来就是 `typedef` 别名，布局相同）。
* 少数与 Odin 关键字冲突的参数名会加 `arg_` 前缀（当前公开 API 中没有
  结构体字段冲突）。

### 回调与函数指针

回调类型（`ImDrawCallback`、`ImGuiInputTextCallback`、`ImGuiSizeCallback`、
`ImGuiMemAllocFunc`、`ImGuiMemFreeFunc`）生成为 `#type proc "c" (...)`；
结构体中的内联函数指针字段（如 `ImGuiPlatformIO` 里的剪贴板回调）同样
生成为 `proc "c" (...)`。

## raylib 后端

[`imgui_raylib/imgui_raylib.odin`](imgui_raylib/imgui_raylib.odin) 完全是
Odin，不依赖额外 C 后端：

* **输入**：鼠标位置 / 按键 / 滚轮、键盘物理键与
  `ImGuiMod_Ctrl/Shift/Alt/Super`、字符输入、焦点变化、剪贴板、鼠标指针形状。
* **纹理**：支持 ImGui 1.93 的 `ImGuiBackendFlags_RendererHasTextures`
  动态纹理协议；用 `raylib.LoadTextureFromImage` 创建字体图集，
  `raylib.UpdateTexture` 更新，`UnloadTexture` 释放。
* **渲染**：把 `ImDrawList` 的索引/顶点数据通过
  `rl.Begin(rl.TRIANGLES)`、`rl.Color4ub`、`rl.TexCoord2f`、`rl.Vertex2f`
  提交；裁剪矩形用 `raylib.BeginScissorMode`（它正确处理 macOS Retina
  缩放与 Y 轴翻转）。
* **状态**：进入时 flush raylib 批次、关闭深度测试/背面剔除、设置 ImGui
  的分离 alpha 混合；退出时恢复 raylib 期望的 GL 状态。

单上下文实现：后端状态是包级变量，同一进程只支持一个 ImGui context
（对本示例足够）。需要多 context 时可把状态改成 `user_data` 传递。

已知限制：

* 不支持 IME、手柄输入和多视口（docking/viewport）。
* 纹理更新走 `raylib.UpdateTexture` 整图重传（只在字体图集增长时发生，
  对示例和常规界面足够）。
* 只绑定公开 API；内部 API、C 可变参数函数、`ImVector<T>` 方法不在绑定中。
* 绑定里包含 `CIMGUI_VARGS0` 条件编译的零可变参封装（`igText0`、
  `igTextColored0` 等），但 Makefile 没有定义该宏，静态库不会导出这些符号。
  查看器改用 `igTextUnformatted`（`text`/`textf`）加文字颜色栈；需要这些封装
  时可在 `CXXFLAGS` 加上 `-DCIMGUI_VARGS0` 后重新编译静态库。

## 平台说明

* 在 macOS arm64 上构建并验证：Odin `dev-2026-12` + Apple clang 21。
* 生成的绑定在 macOS 链接 `system:c++`；Linux 分支使用
  `system:stdc++`（Makefile 假设本机可编译 C++）。
* 静态库是针对当前平台编译的，换机器 / 换架构后请重新 `make`。
* cimgui 及其 `imgui` 子模块由 `.gitmodules` 固定版本（Dear ImGui **1.93.0**，
  tag `1.93dock`）；换机器 / 换架构时先 `make deps` 再 `make`。

## 许可

* Dear ImGui：MIT（`cimgui/imgui/LICENSE.txt`）
* cimgui：MIT（`cimgui/LICENSE`）
* raylib：zlib（Odin 自带的 `vendor:raylib`）
* stb_image：public domain / MIT（`image_decode/stb_image.h`）
