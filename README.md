# interp_ce_project

这是一个按以下架构整理的可综合 Verilog/SystemVerilog 工程：

```text
ce_gen             负责全局节拍
interp_main        负责级联和级间取数
interp2_stage      负责一级 x2
polyphase_fir_core 负责本级 FIR 计算
```

## 目录结构

```text
interp_ce_project/
├── rtl/
│   ├── ce_gen.v
│   ├── polyphase_fir_core.v
│   ├── interp2_stage.v
│   ├── interp_main.v
│   └── wrapper.v              # Vivado 板级封装，Clocking Wizard + BUFGMUX + interp_main
├── tb/
│   ├── tb_ce_gen.v
│   ├── tb_interp_main_repeat.v
│   └── tb_interp_main_modes.v
├── coeffs/
│   ├── demo_even_center.hex
│   ├── demo_odd_center.hex
│   ├── stage0_even_hex.txt
│   └── stage0_odd_hex.txt
└── sim/
    └── run_all.sh
```

## 核心接口

算法顶层模块是 `interp_main`。Vivado 板级顶层示例是 `wrapper`。

关键参数：

```verilog
parameter integer STAGES     = 7;   // 最终工程固定为 7，对应最高 x128 时间基准
parameter integer MAX_STAGES = 7;   // 固定展开 7 级
parameter integer DATA_W     = 24;
parameter integer COEF_W     = 16;
parameter integer ACC_W      = 48;
```

关键接口：

```verilog
input  wire clk;        // 全局高速时钟，频率 Fs_in * 2^STAGES
input  wire rstn;       // 低有效复位
input  wire run;                  // 系统运行使能
input  wire [1:0] cfg_interp_mode;// 0=x4，1=x8，2=x128
input  wire din_valid;            // 外部输入有效
output wire din_ready;            // 顶层输入采样时刻
output wire dout_valid;           // 被选输出级的新样点有效脉冲
```

外部输入应在 `din_ready=1` 的采样拍给出 `din_valid=1` 和稳定的 `din`。

## 变速率时钟与输出级选择方案

本版按赛题的 44.1 kHz / 48 kHz 两个输入采样率族进行修改：

```text
Clocking Wizard IP
    ├── clk_44_max = 5.6448 MHz = 44.1 kHz * 128
    └── clk_48_max = 6.1440 MHz = 48.0 kHz * 128
            ↓
        BUFGMUX 根据 fs_sel 选择当前时钟族
            ↓
        interp_main 固定 STAGES=7, MAX_STAGES=7
            ↓
        cfg_interp_mode 选择输出级
```

`cfg_interp_mode` 编码：

| cfg_interp_mode | 插值倍率 | 输出级 | dout_valid 理论周期，按最高时钟计 |
|---:|---:|---:|---:|
| 2'd0 | x4 | stage1 | 32 拍 |
| 2'd1 | x8 | stage2 | 16 拍 |
| 2'd2 | x128 | stage6 | 1 拍 |

注意：低倍率模式不重新产生低速 `clk`。系统始终工作在当前输入采样率族对应的最高输出采样时钟下，低倍率输出通过选择中间级 `dout/dout_valid` 实现。

`wrapper.v` 中的 `clk_wiz_audio_max` 是 Vivado Clocking Wizard IP 占位实例。实际使用时，需要在 Vivado IP Catalog 中生成同名 IP，或者按实际 IP 名称和端口名修改 `wrapper.v`。

因为本工程在 IP 输出后显式实例化 `BUFGMUX` 做 44.1k/48k 时钟族选择，建议 Clocking Wizard 的 `clk_44_max` 和 `clk_48_max` 输出 buffer 配置为 `None/No buffer`，避免 IP 内部 BUFG 后面再级联 `BUFGMUX`。如果你的 Clocking Wizard 已经固定输出 BUFG 时钟，则应改成使用 IP/时钟资源推荐的 mux 方案，并同步修改 `wrapper.v`。

`fs_sel` 切换建议流程：

```text
run = 0
系统复位
切换 fs_sel
等待 clk_wiz_locked=1
释放复位，并等待 wrapper 内部复位同步释放
保持 run=0 至少 2~3 个 interp_clk 周期，使 cfg_interp_mode 被锁存
run = 1
```

## CE 规律

对于 `STAGES=N`，第 `s` 级满足：

```text
第 s 级输入速率 = Fs_in * 2^s
第 s 级输出速率 = Fs_in * 2^(s+1)
ce_in[s]  周期 = 2^(N-s)
ce_out[s] 周期 = 2^(N-s-1)
```

最后一级 `ce_out[N-1]` 每拍有效，因此最终输出在流水线填满后可做到每拍一个样点。

## 级间保持寄存器

本工程没有简单地把上一级 `valid` 直接接到下一级。原因是：

```text
同一个 posedge 上，上一级刚更新 dout/valid，下一级无法在同一个边沿采到这个新值。
```

因此 `interp2_stage` 内部加入了输出保持寄存器。下一级在自己的 `ce_in` 到来时取走保持数据。这样可以避免同边沿采样竞争。

## 仿真

在安装 Icarus Verilog 后，从工程根目录执行：

```bash
bash sim/run_all.sh
```

包含三个测试：

1. `tb_ce_gen`：检查 `STAGES=7` 时 CE 和 phase 是否符合 x128 最高速率时间基准。
2. `tb_interp_main_repeat`：使用 1 tap 单位系数，在固定 7 级结构下选择 x8 输出。输入 `1,2,3,4,5`，期望被选 stage2 输出中每个输入重复 8 次。
3. `tb_interp_main_modes`：固定 `STAGES=7, MAX_STAGES=7`，检查 x4/x8/x128 三种模式的 `dout_valid` 周期分别为 32/16/1 拍。

VCD 输出：

```text
sim/interp_main_repeat.vcd
sim/interp_main_modes.vcd
```

## 替换为真实系数

`coeffs/stage0_even_hex.txt` 和 `coeffs/stage0_odd_hex.txt` 是从你上传的原始工程保留下来的 119 tap 拆分系数：

```text
even: 60 tap
odd : 59 tap
COEF_SHIFT = 15
```

如果不同 stage 使用不同系数，在 `interp_main` 实例化时分别覆盖：

```verilog
.STAGE0_EVEN_TAPS(60),
.STAGE0_ODD_TAPS (59),
.STAGE0_EVEN_FILE("coeffs/stage0_even_hex.txt"),
.STAGE0_ODD_FILE ("coeffs/stage0_odd_hex.txt"),

.STAGE1_EVEN_TAPS(...),
.STAGE1_ODD_TAPS (...),
.STAGE1_EVEN_FILE("..."),
.STAGE1_ODD_FILE ("...")
```

## Vivado 使用

加入以下 RTL 文件：

```text
rtl/ce_gen.v
rtl/polyphase_fir_core.v
rtl/interp2_stage.v
rtl/interp_main.v
rtl/wrapper.v      # Vivado 板级顶层；仿真 testbench 默认不编译该文件
```

同时把用到的 `.hex/.txt` 系数文件加入工程，并确认仿真/综合时路径可被 `$readmemh` 找到。

## 设计边界

- 该工程按固定 CE 节拍流式工作，不做复杂 backpressure。
- `overflow=1` 表示某一级输出保持寄存器被覆盖，通常说明 CE 配置、`din_valid` 输入节拍或级间取数逻辑不匹配。
- `interp_main.v` 内部仍保留最多 8 级显式参数分支；本赛题变速率方案固定使用 `STAGES=7, MAX_STAGES=7`。

## 本版修正记录

相对于你上传的初版，本版重点修正了以下硬件实现风险：

1. `polyphase_fir_core` 的对称预加从“同位宽相加”改为“先符号扩展到 `DIN_W+1` 再相加”，避免两个满幅同号样点预加时提前溢出。
2. `interp2_stage` 和 `polyphase_fir_core` 增加同步 `clear` 控制；`interp_main` 在 `run=0` 时清空各级保持寄存器、odd pending 和流水线，避免暂停/再次启动后读到旧样点。
3. RTL 内用于仿真的参数合法性 `$display/$finish` 已用 ``ifndef SYNTHESIS`` 保护，降低 Vivado 综合阶段误处理非综合语句的风险。
4. 新增 `tools/check_ce_model.py` 和 `sim/run_model_check.sh`。在没有 Icarus Verilog 的环境下，可以先检查 CE/phase 数学规律；正式 RTL 仍建议跑 `sim/run_all.sh`。

## 快速检查顺序

```bash
# 1. 没有 iverilog 时，先检查 CE 公式
bash sim/run_model_check.sh

# 2. 有 iverilog 时，跑 RTL testbench
bash sim/run_all.sh
```

`run_model_check.sh` 只验证 `STAGES=1..8` 的 `ce_in/ce_out/phase` 规律，不替代 RTL 波形仿真。最终仍以 `tb_ce_gen`、`tb_interp_main_repeat` 和 Vivado 仿真/ILA 观察为准。

## 本版变速率修改记录

在原 CE 级联工程基础上，本版新增/修改：

1. `interp_main.v` 增加 `cfg_interp_mode` 输入。
2. `interp_main.v` 底部输出由固定最后一级改为运行前锁存模式后选择 stage1/stage2/stage6。
3. 最终工程推荐固定 `STAGES=7, MAX_STAGES=7`。
4. 新增 `rtl/wrapper.v`，包含 Clocking Wizard IP 占位实例、`BUFGMUX` 时钟族选择和固定 7 级 `interp_main` 实例。
5. 新增 `tb/tb_interp_main_modes.v`，用于检查 x4/x8/x128 模式下的 `dout_valid` 周期。
6. 系数文件仍使用示例/占位配置；最终性能验证前需要替换每一级真实 FIR 系数。
