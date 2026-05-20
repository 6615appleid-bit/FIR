`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：wrapper
>> 功能说明：
>>   板级顶层封装。用于 Vivado 工程集成：
>>     1. 通过 Clocking Wizard IP 产生两个最高输出采样时钟；
>>     2. 通过 Xilinx BUFGMUX primitive 选择 44.1k / 48k 时钟族；
>>     3. 固定实例化 MAX_STAGES=7 的 interp_main；
>>     4. 通过 cfg_interp_mode 选择 x4 / x8 / x128 输出级。
>>
>> 输入参数：
>>   clk_in          : 板载输入时钟，具体频率由 Clocking Wizard IP 配置
>>   rstn_ext        : 外部低有效复位
>>   fs_sel          : 输入采样率族选择，0=44.1k 族，1=48k 族
>>   cfg_interp_mode : 插值倍率选择，0=x4，1=x8，2=x128
>>   run             : 系统运行使能
>>   din             : 原始输入样点
>>   din_valid       : 原始输入样点有效
>>
>> 输出参数：
>>   din_ready       : 原始输入装载时刻
>>   dout            : 插值输出样点
>>   dout_valid      : 插值输出新样点有效脉冲
>>   dout_hold_valid : 插值输出保持有效状态
>>   overflow        : 任一级保持寄存器覆盖错误
>>   clk_wiz_locked  : Clocking Wizard locked 状态
>>   interp_clk_dbg  : 被选择后的插值系统时钟，仅用于调试/约束确认
>>
>> 设计说明：
>>   1. Clocking Wizard IP 名称默认写成 clk_wiz_audio_max。
>>      需要在 Vivado 中生成同名 IP，并配置两个输出：
>>        clk_44_max = 5.6448 MHz
>>        clk_48_max = 6.144 MHz
>>      若这两个输出后面接本文件中的 BUFGMUX，请在 Clocking Wizard
>>      中将对应输出 buffer 设为 None/No buffer，避免 BUFG 后再级联 BUFGMUX。
>>   2. fs_sel 只能在 run=0 且系统复位/停止状态下切换；不要在数据流运行中切换。
>>   3. 本 wrapper 不产生低速工作时钟，x4/x8/x128 只通过 CE 和输出级选择实现。
***********************************************************/
module wrapper #(
    parameter integer DATA_W     = 24,
    parameter integer COEF_W     = 16,
    parameter integer ACC_W      = 48,
    parameter integer COEF_SHIFT = 15,
    parameter integer SATURATE   = 1,

    // 默认仍复用 stage0 系数文件，最终工程应替换为每一级真实系数文件。
    parameter integer STAGE0_EVEN_TAPS  = 60,
    parameter integer STAGE0_ODD_TAPS   = 59,
    parameter         STAGE0_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE0_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE1_EVEN_TAPS  = 60,
    parameter integer STAGE1_ODD_TAPS   = 59,
    parameter         STAGE1_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE1_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE2_EVEN_TAPS  = 60,
    parameter integer STAGE2_ODD_TAPS   = 59,
    parameter         STAGE2_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE2_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE3_EVEN_TAPS  = 60,
    parameter integer STAGE3_ODD_TAPS   = 59,
    parameter         STAGE3_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE3_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE4_EVEN_TAPS  = 60,
    parameter integer STAGE4_ODD_TAPS   = 59,
    parameter         STAGE4_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE4_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE5_EVEN_TAPS  = 60,
    parameter integer STAGE5_ODD_TAPS   = 59,
    parameter         STAGE5_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE5_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE6_EVEN_TAPS  = 60,
    parameter integer STAGE6_ODD_TAPS   = 59,
    parameter         STAGE6_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE6_ODD_FILE   = "coeffs/stage0_odd_hex.txt"
)(
    input  wire                         clk_in,
    input  wire                         rstn_ext,
    input  wire                         fs_sel,
    input  wire [1:0]                   cfg_interp_mode,
    input  wire                         run,

    input  wire signed [DATA_W-1:0]     din,
    input  wire                         din_valid,
    output wire                         din_ready,

    output wire signed [DATA_W-1:0]     dout,
    output wire                         dout_valid,
    output wire                         dout_hold_valid,
    output wire                         overflow,

    output wire                         clk_wiz_locked,
    output wire                         interp_clk_dbg
);

    /***********************************************************
    >> 一、Clocking Wizard IP 输出两个最高采样时钟
    >> 注意：
    >>   该模块需要由 Vivado IP Catalog 生成。
    >>   生成 IP 时，请保证端口名与下方实例一致，或者按实际 IP 端口名修改本例。
    ***********************************************************/
    wire clk_44_max;
    wire clk_48_max;

    clk_wiz_audio_max u_clk_wiz_audio_max (
        .clk_in1    (clk_in),
        .resetn     (rstn_ext),
        .clk_44_max (clk_44_max),   // 5.6448 MHz = 44.1 kHz * 128
        .clk_48_max (clk_48_max),   // 6.1440 MHz = 48.0 kHz * 128
        .locked     (clk_wiz_locked)
    );

    /***********************************************************
    >> 二、使用 BUFGMUX 选择当前输入采样率时钟族
    >> 说明：
    >>   fs_sel=0 选择 44.1k 族最高时钟；
    >>   fs_sel=1 选择 48k 族最高时钟。
    ***********************************************************/
    wire interp_clk;

    BUFGMUX u_bufgmux_interp_clk (
        .I0 (clk_44_max),
        .I1 (clk_48_max),
        .S  (fs_sel),
        .O  (interp_clk)
    );

    assign interp_clk_dbg = interp_clk;

    /***********************************************************
    >> 三、复位与运行门控
    >> 说明：
    >>   clk_wiz_locked 失效或外部复位时异步拉低复位；
    >>   复位释放同步到被 BUFGMUX 选中的 interp_clk 域。
    ***********************************************************/
    wire rstn_async = rstn_ext & clk_wiz_locked;
    reg  [1:0] rstn_sync;

    always @(posedge interp_clk or negedge rstn_async) begin
        if (!rstn_async) begin
            rstn_sync <= 2'b00;
        end
        else begin
            rstn_sync <= {rstn_sync[0], 1'b1};
        end
    end

    wire rstn_interp = rstn_sync[1];
    wire run_interp  = run & rstn_interp;

    /***********************************************************
    >> 四、固定 7 级 x128 时间基准插值主模块
    ***********************************************************/
    interp_main #(
        .STAGES     (7),
        .MAX_STAGES (7),
        .DATA_W     (DATA_W),
        .COEF_W     (COEF_W),
        .ACC_W      (ACC_W),
        .COEF_SHIFT (COEF_SHIFT),
        .SATURATE   (SATURATE),

        .STAGE0_EVEN_TAPS (STAGE0_EVEN_TAPS),
        .STAGE0_ODD_TAPS  (STAGE0_ODD_TAPS),
        .STAGE0_EVEN_FILE (STAGE0_EVEN_FILE),
        .STAGE0_ODD_FILE  (STAGE0_ODD_FILE),
        .STAGE1_EVEN_TAPS (STAGE1_EVEN_TAPS),
        .STAGE1_ODD_TAPS  (STAGE1_ODD_TAPS),
        .STAGE1_EVEN_FILE (STAGE1_EVEN_FILE),
        .STAGE1_ODD_FILE  (STAGE1_ODD_FILE),
        .STAGE2_EVEN_TAPS (STAGE2_EVEN_TAPS),
        .STAGE2_ODD_TAPS  (STAGE2_ODD_TAPS),
        .STAGE2_EVEN_FILE (STAGE2_EVEN_FILE),
        .STAGE2_ODD_FILE  (STAGE2_ODD_FILE),
        .STAGE3_EVEN_TAPS (STAGE3_EVEN_TAPS),
        .STAGE3_ODD_TAPS  (STAGE3_ODD_TAPS),
        .STAGE3_EVEN_FILE (STAGE3_EVEN_FILE),
        .STAGE3_ODD_FILE  (STAGE3_ODD_FILE),
        .STAGE4_EVEN_TAPS (STAGE4_EVEN_TAPS),
        .STAGE4_ODD_TAPS  (STAGE4_ODD_TAPS),
        .STAGE4_EVEN_FILE (STAGE4_EVEN_FILE),
        .STAGE4_ODD_FILE  (STAGE4_ODD_FILE),
        .STAGE5_EVEN_TAPS (STAGE5_EVEN_TAPS),
        .STAGE5_ODD_TAPS  (STAGE5_ODD_TAPS),
        .STAGE5_EVEN_FILE (STAGE5_EVEN_FILE),
        .STAGE5_ODD_FILE  (STAGE5_ODD_FILE),
        .STAGE6_EVEN_TAPS (STAGE6_EVEN_TAPS),
        .STAGE6_ODD_TAPS  (STAGE6_ODD_TAPS),
        .STAGE6_EVEN_FILE (STAGE6_EVEN_FILE),
        .STAGE6_ODD_FILE  (STAGE6_ODD_FILE)
    ) u_interp_main (
        .clk             (interp_clk),
        .rstn            (rstn_interp),
        .run             (run_interp),
        .cfg_interp_mode (cfg_interp_mode),
        .din             (din),
        .din_valid       (din_valid),
        .din_ready       (din_ready),
        .dout            (dout),
        .dout_valid      (dout_valid),
        .dout_hold_valid (dout_hold_valid),
        .overflow        (overflow)
    );

endmodule
