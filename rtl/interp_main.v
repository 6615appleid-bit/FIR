`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：interp_main
>> 功能说明：
>>   固定最大 7 级时间基准的多级 x2 插值顶层。
>>   架构：
>>     ce_gen             负责全局节拍
>>     interp_main        负责级联和级间取数
>>     interp2_stage      负责一级 x2
>>     polyphase_fir_core 负责本级 FIR 计算
>>
>> 输入参数：
>>   clk             : 全局最高输出采样时钟，频率为 Fs_in * 128
>>   rstn            : 低有效复位
>>   run             : 系统运行使能
>>   cfg_interp_mode : 插值倍率选择，0=x4，1=x8，2=x128
>>   din             : 原始输入采样流
>>   din_valid       : 原始输入有效；外部应在 din_ready=1 时给出新样点
>>
>> 输出参数：
>>   din_ready       : 顶层输入装载时刻，高电平 1 拍
>>   dout            : 最终输出采样流
>>   dout_valid      : 最终输出新样点有效脉冲，高电平 1 拍
>>   dout_hold_valid : 最终输出保持寄存器有效状态
>>   overflow        : 任一级输出保持寄存器发生覆盖，表示节拍或输入有效异常
>>
>> 设计说明：
>>   1. 推荐最终工程固定 STAGES=7、MAX_STAGES=7；
>>   2. CE 按 x128 最高速率时间基准产生；
>>   3. x4 选择 stage1 输出，x8 选择 stage2 输出，x128 选择 stage6 输出；
>>   4. 级间不使用 ready/valid 背压，只使用 CE 固定节拍；
>>   5. 级间增加保持寄存器，避免同一时钟沿采样竞争。
***********************************************************/
module interp_main #(
    parameter integer STAGES     = 7,
    parameter integer MAX_STAGES = 7,

    parameter integer DATA_W     = 24,
    parameter integer COEF_W     = 16,
    parameter integer ACC_W      = 48,
    parameter integer COEF_SHIFT = 15,
    parameter integer SATURATE   = 1,

    // 插值倍率选择编码。最终工程使用 MAX_STAGES=7 的最高速率时间基准。
    parameter [1:0] MODE_X4      = 2'd0,
    parameter [1:0] MODE_X8      = 2'd1,
    parameter [1:0] MODE_X128    = 2'd2,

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
    parameter         STAGE6_ODD_FILE   = "coeffs/stage0_odd_hex.txt",
    parameter integer STAGE7_EVEN_TAPS  = 60,
    parameter integer STAGE7_ODD_TAPS   = 59,
    parameter         STAGE7_EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         STAGE7_ODD_FILE   = "coeffs/stage0_odd_hex.txt"
)(
    input  wire                         clk,
    input  wire                         rstn,
    input  wire                         run,
    input  wire [1:0]                   cfg_interp_mode,

    input  wire signed [DATA_W-1:0]     din,
    input  wire                         din_valid,
    output wire                         din_ready,

    output wire signed [DATA_W-1:0]     dout,
    output wire                         dout_valid,
    output wire                         dout_hold_valid,
    output wire                         overflow
);

    /***********************************************************
    >> 一、参数合法性检查
    ***********************************************************/
`ifndef SYNTHESIS
    initial begin
        if (STAGES < 1) begin
            $display("ERROR: STAGES must be >= 1.");
            $finish;
        end
        if (STAGES > MAX_STAGES) begin
            $display("ERROR: STAGES must be <= MAX_STAGES.");
            $finish;
        end
        if (MAX_STAGES < 7) begin
            $display("ERROR: MAX_STAGES must be >= 7 for x4/x8/x128 runtime output selection.");
            $finish;
        end
        if (MAX_STAGES > 8) begin
            $display("ERROR: this interp_main.v provides explicit stage parameters only for 8 stages.");
            $finish;
        end
        if (STAGES < 7) begin
            $display("WARNING: final variable-rate design should use STAGES=7. Current STAGES=%0d is only suitable for reduced simulation.", STAGES);
        end
    end
`endif

    /***********************************************************
    >> 二、CE 生成
    ***********************************************************/
    wire [STAGES-1:0] ce_in;
    wire [STAGES-1:0] ce_out;
    wire [STAGES-1:0] phase;

    ce_gen #(
        .STAGES(STAGES)
    ) u_ce_gen (
        .clk    (clk),
        .rstn   (rstn),
        .run    (run),
        .ce_in  (ce_in),
        .ce_out (ce_out),
        .phase  (phase)
    );

    assign din_ready = ce_in[0] & run;

    // run 拉低时同步清空各级内部状态，避免再次启动时取到旧的保持数据。
    wire clear_stage = ~run;

    /***********************************************************
    >> 三、级间信号
    ***********************************************************/
    wire [MAX_STAGES*DATA_W-1:0] stage_data;
    wire [MAX_STAGES-1:0]        stage_valid;
    wire [MAX_STAGES-1:0]        stage_new;
    wire [MAX_STAGES-1:0]        stage_overflow;
    wire [MAX_STAGES-1:0]        in_load;

    genvar g;
    generate
        for (g = 0; g < MAX_STAGES; g = g + 1) begin : GEN_STAGE_CHAIN
            if (g < STAGES) begin : GEN_ACTIVE
                wire signed [DATA_W-1:0] stage_din_g;
                wire                     stage_take_g;

                if (g == 0) begin : GEN_SRC0
                    assign stage_din_g = din;
                    assign in_load[g]  = ce_in[g] & din_valid;
                end
                else begin : GEN_SRCN
                    assign stage_din_g = stage_data[((g-1)*DATA_W) +: DATA_W];
                    assign in_load[g]  = ce_in[g] & stage_valid[g-1];
                end

                if (g < MAX_STAGES-1) begin : GEN_TAKE_NORMAL
                    assign stage_take_g = (g < STAGES-1) ? in_load[g+1] : 1'b1;
                end
                else begin : GEN_TAKE_LAST_INDEX
                    assign stage_take_g = (g < STAGES-1) ? 1'b0 : 1'b1;
                end

                if (g == 0) begin : GEN_STAGE0
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE0_EVEN_TAPS),
                        .ODD_TAPS   (STAGE0_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE0_EVEN_FILE),
                        .ODD_FILE   (STAGE0_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 1) begin : GEN_STAGE1
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE1_EVEN_TAPS),
                        .ODD_TAPS   (STAGE1_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE1_EVEN_FILE),
                        .ODD_FILE   (STAGE1_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 2) begin : GEN_STAGE2
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE2_EVEN_TAPS),
                        .ODD_TAPS   (STAGE2_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE2_EVEN_FILE),
                        .ODD_FILE   (STAGE2_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 3) begin : GEN_STAGE3
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE3_EVEN_TAPS),
                        .ODD_TAPS   (STAGE3_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE3_EVEN_FILE),
                        .ODD_FILE   (STAGE3_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 4) begin : GEN_STAGE4
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE4_EVEN_TAPS),
                        .ODD_TAPS   (STAGE4_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE4_EVEN_FILE),
                        .ODD_FILE   (STAGE4_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 5) begin : GEN_STAGE5
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE5_EVEN_TAPS),
                        .ODD_TAPS   (STAGE5_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE5_EVEN_FILE),
                        .ODD_FILE   (STAGE5_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 6) begin : GEN_STAGE6
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE6_EVEN_TAPS),
                        .ODD_TAPS   (STAGE6_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE6_EVEN_FILE),
                        .ODD_FILE   (STAGE6_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
                else if (g == 7) begin : GEN_STAGE7
                    interp2_stage #(
                        .DIN_W      (DATA_W),
                        .COEF_W     (COEF_W),
                        .ACC_W      (ACC_W),
                        .OUT_W      (DATA_W),
                        .EVEN_TAPS  (STAGE7_EVEN_TAPS),
                        .ODD_TAPS   (STAGE7_ODD_TAPS),
                        .COEF_SHIFT (COEF_SHIFT),
                        .SATURATE   (SATURATE),
                        .EVEN_FILE  (STAGE7_EVEN_FILE),
                        .ODD_FILE   (STAGE7_ODD_FILE)
                    ) u_stage (
                        .clk        (clk),
                        .rstn       (rstn),
                        .clear      (clear_stage),
                        .ce         (ce_out[g]),
                        .in_load    (in_load[g]),
                        .phase      (phase[g]),
                        .din        (stage_din_g),
                        .out_take   (stage_take_g),
                        .dout       (stage_data[(g*DATA_W) +: DATA_W]),
                        .dout_valid (stage_valid[g]),
                        .dout_new   (stage_new[g]),
                        .overflow   (stage_overflow[g])
                    );
                end
            end
            else begin : GEN_INACTIVE
                assign stage_data[(g*DATA_W) +: DATA_W] = {DATA_W{1'b0}};
                assign stage_valid[g]   = 1'b0;
                assign stage_new[g]     = 1'b0;
                assign stage_overflow[g]= 1'b0;
                assign in_load[g]       = 1'b0;
            end
        end
    endgenerate

    /***********************************************************
    >> 四、倍率模式寄存
    >> 说明：
    >>   cfg_interp_mode 只在 run=0 时装载。系统运行期间不建议切换
    >>   插值倍率，避免输出级和 dout_valid 节拍在数据流中间突变。
    ***********************************************************/
    reg [1:0] interp_mode_r;

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            interp_mode_r <= MODE_X128;
        end
        else if (!run) begin
            interp_mode_r <= cfg_interp_mode;
        end
    end

    /***********************************************************
    >> 五、顶层输出选择
    >> 说明：
    >>   stage0 输出 x2，stage1 输出 x4，stage2 输出 x8，...，
    >>   stage6 输出 x128。
    >>   dout_valid 必须和被选择级的 dout_new 同步选择，不能只选择 dout。
    ***********************************************************/
    reg signed [DATA_W-1:0] dout_mux;
    reg                     dout_valid_mux;
    reg                     dout_hold_valid_mux;

    always @(*) begin
        case (interp_mode_r)
            MODE_X4: begin
                dout_mux            = stage_data[(1*DATA_W) +: DATA_W];
                dout_valid_mux      = stage_new[1];
                dout_hold_valid_mux = stage_valid[1];
            end

            MODE_X8: begin
                dout_mux            = stage_data[(2*DATA_W) +: DATA_W];
                dout_valid_mux      = stage_new[2];
                dout_hold_valid_mux = stage_valid[2];
            end

            MODE_X128: begin
                dout_mux            = stage_data[(6*DATA_W) +: DATA_W];
                dout_valid_mux      = stage_new[6];
                dout_hold_valid_mux = stage_valid[6];
            end

            default: begin
                dout_mux            = stage_data[(6*DATA_W) +: DATA_W];
                dout_valid_mux      = stage_new[6];
                dout_hold_valid_mux = stage_valid[6];
            end
        endcase
    end

    assign dout            = dout_mux;
    assign dout_valid      = dout_valid_mux;
    assign dout_hold_valid = dout_hold_valid_mux;
    assign overflow        = |stage_overflow;

endmodule
