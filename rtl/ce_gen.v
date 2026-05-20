`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：ce_gen
>> 功能说明：
>>   根据总插值级数 STAGES，产生各级 x2 插值模块所需的
>>   ce_in、ce_out 和 phase 信号。
>>
>> 输入参数：
>>   clk   : 全局高速时钟，频率为 Fs_in * 2^STAGES
>>   rstn  : 低有效复位
>>   run   : 系统运行使能
>>
>> 输出参数：
>>   ce_in[s]  : 第 s 级输入装载时刻，高电平 1 拍
>>   ce_out[s] : 第 s 级输出相位推进时刻，高电平 1 拍
>>   phase[s]  : 第 s 级当前输出相位，0=even，1=odd
>>
>> 设计约束：
>>   1. STAGES >= 1；
>>   2. s=0 表示第一级，s=STAGES-1 表示最后一级；
>>   3. ce_out[STAGES-1] 每拍有效，因此最后一级按最终采样率输出；
>>   4. ce_in[s] 一定是 ce_out[s] 的子集，且只出现在 even 相位。
***********************************************************/
module ce_gen #(
    parameter integer STAGES = 7
)(
    input  wire                  clk,
    input  wire                  rstn,
    input  wire                  run,

    output wire [STAGES-1:0]     ce_in,
    output wire [STAGES-1:0]     ce_out,
    output wire [STAGES-1:0]     phase
);

    /***********************************************************
    >> 一、参数合法性提示
    ***********************************************************/
`ifndef SYNTHESIS
    initial begin
        if (STAGES < 1) begin
            $display("ERROR: ce_gen parameter STAGES must be >= 1.");
            $finish;
        end
    end
`endif

    /***********************************************************
    >> 二、全局相位计数器
    >> 说明：
    >>   cnt 的周期为 2^STAGES。
    >>   一个完整周期对应一个原始输入采样周期。
    ***********************************************************/
    reg [STAGES-1:0] cnt;

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            cnt <= {STAGES{1'b0}};
        end
        else if (run) begin
            cnt <= cnt + {{(STAGES-1){1'b0}}, 1'b1};
        end
        else begin
            cnt <= {STAGES{1'b0}};
        end
    end

    /***********************************************************
    >> 三、各级 CE 和 phase 生成
    >> 规律：
    >>   第 s 级输入速率  = Fs_in * 2^s
    >>   第 s 级输出速率  = Fs_in * 2^(s+1)
    >>   ce_in[s] 周期   = 2^(STAGES-s)
    >>   ce_out[s] 周期  = 2^(STAGES-s-1)
    ***********************************************************/
    genvar s;
    generate
        for (s = 0; s < STAGES; s = s + 1) begin : GEN_CE
            localparam integer IN_DIV_LOG2  = STAGES - s;
            localparam integer OUT_DIV_LOG2 = STAGES - s - 1;

            assign ce_in[s] = run &&
                              (cnt[IN_DIV_LOG2-1:0] == {IN_DIV_LOG2{1'b0}});

            if (OUT_DIV_LOG2 == 0) begin : GEN_LAST
                assign ce_out[s] = run;
                assign phase[s]  = cnt[0];
            end
            else begin : GEN_NORMAL
                assign ce_out[s] = run &&
                                   (cnt[OUT_DIV_LOG2-1:0] == {OUT_DIV_LOG2{1'b0}});
                assign phase[s]  = cnt[OUT_DIV_LOG2];
            end
        end
    endgenerate

endmodule
