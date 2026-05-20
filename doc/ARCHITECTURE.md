# 架构说明

## 1. 总体方案

系统采用单一高速时钟：

```text
Fclk = Fs_in * 2^STAGES
```

所有插值级都在同一个 `clk` 下工作，但每一级只在自己的 `ce_out[s]` 有效时推进流水线。

## 2. 每一级的职责

```text
ce_gen             ：产生 ce_in / ce_out / phase
interp_main        ：生成多级级联，处理级间取数
interp2_stage      ：封装一级 x2，并保持输出
polyphase_fir_core ：完成 even/odd polyphase FIR 运算
```

## 3. 为什么需要输出保持寄存器

若直接级联：

```text
stage0.dout_valid -> stage1.in_load
```

在同一个时钟沿上，`stage0.dout_valid` 刚更新，`stage1` 不可能同拍采到更新后的值。这样会导致下一级漏采或相位错位。

本工程的处理方式：

```text
stage0 core 输出脉冲
        ↓
stage0 输出保持寄存器
        ↓
stage1 在下一次 ce_in[1] 到来时取走
```

因此，级间只靠 CE 固定节拍即可稳定级联。

## 4. phase 定义

每一级只有两个相位：

```text
phase = 0：even 相
phase = 1：odd 相
```

`ce_in[s]` 只会出现在该级 `phase=0` 的输出槽位。`polyphase_fir_core` 在 `load=1` 的同拍把 `din` 纳入 even 相计算，下一次 odd 相使用同一组延时线数据。

## 5. 流水线延迟

`polyphase_fir_core` 内部为三段计算流水：

```text
预加 -> 乘法 -> 累加/缩放输出
```

级间保持寄存器会再增加 1 个高速时钟周期。该延迟只影响启动填充时间，不改变稳态输出速率。

## 实现风险修正说明

- 预加器必须比输入样点多 1 bit。两个 `DIN_W` signed 数在 Verilog 中直接相加时，表达式结果可能仍按 `DIN_W` 计算，赋值到更宽寄存器前已经溢出。本工程在 `polyphase_fir_core` 中使用 `sample_to_preadd()` 先扩展到 `DIN_W+1`。
- `run` 不只控制 `ce_gen`，还需要清空各级状态。否则 `run` 拉低后再拉高，级间保持寄存器和 odd 相待发状态可能残留旧样点。本工程在 `interp_main` 内产生 `clear_stage=~run`，同步清空每一级。
- `overflow` 是结构错误指示。若正常连续输入、CE 公式正确，则不应置位；一旦置位，优先检查 `din_valid` 是否只在 `din_ready` 对齐拍给出，以及级数/文件参数是否一致。


## 变速率时钟选择补充

当前推荐的赛题实现方式为：

```text
clk_in
  ↓
Vivado Clocking Wizard IP
  ├── 5.6448 MHz：44.1 kHz * 128
  └── 6.1440 MHz：48.0 kHz * 128
  ↓
BUFGMUX，fs_sel 选择当前采样率族
  ↓
interp_main，固定 STAGES=7, MAX_STAGES=7
  ↓
输出级选择：x4=stage1，x8=stage2，x128=stage6
```

该方案只切换两个最高速率时钟族，不在 RTL fabric 中生成 176.4/192/352.8/384 kHz 等低速工作时钟。低倍率输出通过 `cfg_interp_mode` 选择中间级输出，并同步选择对应级的 `dout_valid`。

`cfg_interp_mode` 只在 `run=0` 时由 `interp_main` 锁存，运行中切换不会立即生效。切换输入采样率族 `fs_sel` 时，应先停止系统并复位，避免时钟切换期间的数据流不连续。
