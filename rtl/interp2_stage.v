`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：interp2_stage
>> 功能说明：
>>   单级 x2 插值模块封装。
>>   内部包含 polyphase_fir_core，并增加一级输出保持寄存器，
>>   用于解决同一时钟沿下“上一级刚输出、下一级无法同拍采样”的问题。
>>
>> 输入参数：
>>   clk       : 全局高速时钟
>>   rstn      : 低有效复位
>>   clear     : 同步清空保持寄存器和内部 core 状态，高有效
>>   ce        : 本级输出相位推进使能
>>   in_load   : 本级装载输入样点使能，高电平 1 拍
>>   phase     : 本级当前输出相位，0=even，1=odd
>>   din       : 本级输入样点
>>   out_take  : 下一级已经在本拍取走 dout，用于清除保持寄存器
>>
>> 输出参数：
>>   dout      : 本级输出保持数据
>>   dout_valid: 本级输出保持数据有效
>>   dout_new  : 本拍产生了新的本级输出，高电平 1 拍
>>   overflow  : 输出保持寄存器未被取走又来了新数据，表示节拍配置错误
>>
>> 设计说明：
>>   1. core_valid 是内部 FIR 输出脉冲；
>>   2. dout_valid 是保持型 valid，会保持到 out_take 或被新数据覆盖；
>>   3. 级联时，下一级使用 ce_in && dout_valid 作为 in_load；
>>   4. 当 core_valid 与 out_take 同拍发生时，旧数据被下一级取走，
>>      新数据进入保持寄存器，不构成 overflow。
***********************************************************/
module interp2_stage #(
    parameter integer DIN_W      = 24,
    parameter integer COEF_W     = 16,
    parameter integer ACC_W      = 48,
    parameter integer OUT_W      = 24,

    parameter integer EVEN_TAPS  = 60,
    parameter integer ODD_TAPS   = 59,
    parameter integer COEF_SHIFT = 15,
    parameter integer SATURATE   = 1,

    parameter         EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         ODD_FILE   = "coeffs/stage0_odd_hex.txt"
)(
    input  wire                          clk,
    input  wire                          rstn,
    input  wire                          clear,

    input  wire                          ce,
    input  wire                          in_load,
    input  wire                          phase,
    input  wire signed [DIN_W-1:0]       din,

    input  wire                          out_take,

    output reg  signed [OUT_W-1:0]       dout,
    output reg                           dout_valid,
    output reg                           dout_new,
    output reg                           overflow
);

    /***********************************************************
    >> 一、core 输出信号
    ***********************************************************/
    wire                         core_valid;
    wire signed [OUT_W-1:0]      core_dout;

    /***********************************************************
    >> 二、算法 core 实例化
    ***********************************************************/
    polyphase_fir_core #(
        .DIN_W      (DIN_W),
        .COEF_W     (COEF_W),
        .ACC_W      (ACC_W),
        .OUT_W      (OUT_W),
        .EVEN_TAPS  (EVEN_TAPS),
        .ODD_TAPS   (ODD_TAPS),
        .COEF_SHIFT (COEF_SHIFT),
        .SATURATE   (SATURATE),
        .EVEN_FILE  (EVEN_FILE),
        .ODD_FILE   (ODD_FILE)
    ) u_core (
        .clk        (clk),
        .rstn       (rstn),
        .clear      (clear),
        .ce         (ce),
        .load       (in_load),
        .phase      (phase),
        .din        (din),
        .valid      (core_valid),
        .dout       (core_dout)
    );

    /***********************************************************
    >> 三、输出保持寄存器
    ***********************************************************/
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            dout       <= {OUT_W{1'b0}};
            dout_valid <= 1'b0;
            dout_new   <= 1'b0;
            overflow   <= 1'b0;
        end
        else if (clear) begin
            dout       <= {OUT_W{1'b0}};
            dout_valid <= 1'b0;
            dout_new   <= 1'b0;
            overflow   <= 1'b0;
        end
        else begin
            dout_new <= 1'b0;

            if (core_valid) begin
                if (dout_valid && !out_take) begin
                    overflow <= 1'b1;
                end
                dout       <= core_dout;
                dout_valid <= 1'b1;
                dout_new   <= 1'b1;
            end
            else if (out_take) begin
                dout_valid <= 1'b0;
            end
        end
    end

endmodule
