`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：polyphase_fir_core
>> 功能说明：
>>   x2 插值 Polyphase FIR 算法核心。
>>   本版本适配“全局高速时钟 + CE 时钟使能”级联系统。
>>
>> 输入参数：
>>   clk        : 全局高速时钟
>>   rstn       : 低有效复位
>>   clear      : 同步清空内部状态，高有效；用于 run 拉低后清除旧数据
>>   ce         : 本级输出相位推进使能，ce=1 时流水线推进一格
>>   load       : 本级装载一个新输入样点，必须与 ce 同拍有效
>>   phase      : 当前输出相位，0=even，1=odd
>>   din        : 输入样点，不是插 0 后的数据
>>
>> 输出参数：
>>   valid      : 输出样点有效，高电平 1 拍
>>   dout       : 输出样点
>>
>> 设计说明：
>>   1. ce=0 时，内部流水线、延时线、相位相关寄存器均不推进；
>>   2. load=1 且 phase=0 时，当前 din 会立即参与 even 相计算；
>>   3. phase=1 时，模块输出上一输入样点对应的 odd 相；
>>   4. 内部利用每相系数的线性相位对称性进行预加；
>>   5. 输出 valid 为脉冲，不在 ce=0 周期保持。
>>
>> 系数文件格式：
>>   EVEN_FILE：even 相完整系数，顺序 h[0], h[2], h[4], ...
>>   ODD_FILE ：odd  相完整系数，顺序 h[1], h[3], h[5], ...
***********************************************************/
module polyphase_fir_core #(
    parameter integer DIN_W      = 24,
    parameter integer COEF_W     = 16,
    parameter integer ACC_W      = 48,
    parameter integer OUT_W      = 24,

    parameter integer EVEN_TAPS  = 3,
    parameter integer ODD_TAPS   = 3,

    parameter integer COEF_SHIFT = 15,
    parameter integer SATURATE   = 1,

    parameter         EVEN_FILE  = "coeffs/stage0_even_hex.txt",
    parameter         ODD_FILE   = "coeffs/stage0_odd_hex.txt"
)(
    input  wire                          clk,
    input  wire                          rstn,
    input  wire                          clear,

    input  wire                          ce,
    input  wire                          load,
    input  wire                          phase,
    input  wire signed [DIN_W-1:0]       din,

    output reg                           valid,
    output reg  signed [OUT_W-1:0]       dout
);

    /***********************************************************
    >> 一、局部参数定义
    ***********************************************************/
    localparam integer PHASE_TAPS_MAX   = (EVEN_TAPS > ODD_TAPS) ? EVEN_TAPS : ODD_TAPS;
    localparam integer EVEN_PAIRS       = EVEN_TAPS / 2;
    localparam integer ODD_PAIRS        = ODD_TAPS  / 2;
    localparam integer EVEN_HAS_CENTER  = EVEN_TAPS % 2;
    localparam integer ODD_HAS_CENTER   = ODD_TAPS  % 2;
    localparam integer PAIRS_MAX_RAW    = (EVEN_PAIRS >= ODD_PAIRS) ? EVEN_PAIRS : ODD_PAIRS;
    localparam integer PAIRS_MAX        = (PAIRS_MAX_RAW < 1) ? 1 : PAIRS_MAX_RAW;
    localparam integer PREADD_W         = DIN_W + 1;
    localparam integer MULT_W           = PREADD_W + COEF_W;
    localparam integer CENTER_MULT_W    = DIN_W + COEF_W;

    /***********************************************************
    >> 二、参数合法性检查
    ***********************************************************/
`ifndef SYNTHESIS
    initial begin
        if (EVEN_TAPS < 1 || ODD_TAPS < 1) begin
            $display("ERROR: EVEN_TAPS and ODD_TAPS must be >= 1.");
            $finish;
        end
        if (ACC_W < MULT_W) begin
            $display("ERROR: ACC_W is too small. ACC_W must be >= DIN_W+1+COEF_W.");
            $finish;
        end
        if (ACC_W < CENTER_MULT_W) begin
            $display("ERROR: ACC_W is too small. ACC_W must be >= DIN_W+COEF_W.");
            $finish;
        end
        if (ACC_W < OUT_W) begin
            $display("ERROR: ACC_W must be >= OUT_W.");
            $finish;
        end
    end
`endif

    /***********************************************************
    >> 三、相位系数存储
    ***********************************************************/
    reg signed [COEF_W-1:0] coef_even [0:EVEN_TAPS-1];
    reg signed [COEF_W-1:0] coef_odd  [0:ODD_TAPS-1];

    integer i;
    initial begin
        for (i = 0; i < EVEN_TAPS; i = i + 1) begin
            coef_even[i] = {COEF_W{1'b0}};
        end
        for (i = 0; i < ODD_TAPS; i = i + 1) begin
            coef_odd[i] = {COEF_W{1'b0}};
        end

        $readmemh(EVEN_FILE, coef_even);
        $readmemh(ODD_FILE , coef_odd );
    end

    /***********************************************************
    >> 四、输入延时线与当前计算用 tap 数据
    >> 说明：
    >>   load=1 时，tap_data[0] 直接使用 din，tap_data[k] 使用旧的
    >>   sample_mem[k-1]，从而实现“装载同拍计算 even 相”。
    ***********************************************************/
    reg  signed [DIN_W-1:0] sample_mem [0:PHASE_TAPS_MAX-1];
    wire signed [DIN_W-1:0] tap_data   [0:PHASE_TAPS_MAX-1];

    genvar t;
    generate
        for (t = 0; t < PHASE_TAPS_MAX; t = t + 1) begin : GEN_TAP_DATA
            if (t == 0) begin : GEN_TAP0
                assign tap_data[t] = load ? din : sample_mem[t];
            end
            else begin : GEN_TAPN
                assign tap_data[t] = load ? sample_mem[t-1] : sample_mem[t];
            end
        end
    endgenerate

    /***********************************************************
    >> 五、输入有效窗口
    >> 说明：
    >>   一个 load 对应两个输出相位：even 和 odd。
    >>   phase=0 且 load=1：发射 even，并记录 odd_pending；
    >>   phase=1 且 odd_pending=1：发射 odd，并清除 odd_pending。
    ***********************************************************/
    reg odd_pending;
    reg launch_valid;

    /***********************************************************
    >> 六、第 0 级流水：预加
    ***********************************************************/
    reg                         vld_s0;
    reg                         phase_s0;
    reg signed [PREADD_W-1:0]   preadd_s0 [0:PAIRS_MAX-1];
    reg signed [DIN_W-1:0]      center_data_s0;
    reg                         center_en_s0;

    /***********************************************************
    >> 七、第 1 级流水：乘法
    ***********************************************************/
    reg                         vld_s1;
    reg                         phase_s1;
    reg signed [MULT_W-1:0]     mult_s1 [0:PAIRS_MAX-1];
    reg signed [CENTER_MULT_W-1:0] center_mult_s1;

    /***********************************************************
    >> 八、第 2 级流水：求和累加
    ***********************************************************/
    reg                         vld_s2;
    reg                         phase_s2;
    reg signed [ACC_W-1:0]      acc_s2;

    /***********************************************************
    >> 九、函数：累加结果缩放、截位或饱和输出
    ***********************************************************/
    function signed [OUT_W-1:0] acc_to_out;
        input signed [ACC_W-1:0] acc_data;
        reg   signed [ACC_W-1:0] shifted;
        reg   signed [ACC_W-1:0] max_pos;
        reg   signed [ACC_W-1:0] min_neg;
        reg   signed [ACC_W-1:0] one;
        begin
            shifted = acc_data >>> COEF_SHIFT;
            one     = {{(ACC_W-1){1'b0}}, 1'b1};
            max_pos = (one <<< (OUT_W-1)) - one;
            min_neg = -(one <<< (OUT_W-1));

            if (SATURATE != 0) begin
                if (shifted > max_pos) begin
                    acc_to_out = {1'b0, {(OUT_W-1){1'b1}}};
                end
                else if (shifted < min_neg) begin
                    acc_to_out = {1'b1, {(OUT_W-1){1'b0}}};
                end
                else begin
                    acc_to_out = shifted[OUT_W-1:0];
                end
            end
            else begin
                acc_to_out = shifted[OUT_W-1:0];
            end
        end
    endfunction

    /***********************************************************
    >> 十、组合逻辑：第 1 级乘法结果求和
    ***********************************************************/
    reg signed [ACC_W-1:0] sum_mult_comb;
    integer m;
    always @(*) begin
        sum_mult_comb = {ACC_W{1'b0}};

        if (phase_s1 == 1'b0) begin
            for (m = 0; m < EVEN_PAIRS; m = m + 1) begin
                sum_mult_comb = sum_mult_comb + mult_s1[m];
            end
            if (EVEN_HAS_CENTER) begin
                sum_mult_comb = sum_mult_comb + center_mult_s1;
            end
        end
        else begin
            for (m = 0; m < ODD_PAIRS; m = m + 1) begin
                sum_mult_comb = sum_mult_comb + mult_s1[m];
            end
            if (ODD_HAS_CENTER) begin
                sum_mult_comb = sum_mult_comb + center_mult_s1;
            end
        end
    end

    /***********************************************************
    >> 十一、函数：输入样点符号扩展到预加位宽
    >> 说明：
    >>   Verilog 中两个 DIN_W 操作数直接相加时，结果仍可能只有 DIN_W 位。
    >>   因此预加前必须先扩展到 PREADD_W，避免满幅同号相加溢出。
    ***********************************************************/
    function signed [PREADD_W-1:0] sample_to_preadd;
        input signed [DIN_W-1:0] x;
        begin
            sample_to_preadd = {{(PREADD_W-DIN_W){x[DIN_W-1]}}, x};
        end
    endfunction

    /***********************************************************
    >> 十二、主时序逻辑
    ***********************************************************/
    integer k;
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            odd_pending     <= 1'b0;
            launch_valid    <= 1'b0;

            vld_s0          <= 1'b0;
            phase_s0        <= 1'b0;
            center_data_s0  <= {DIN_W{1'b0}};
            center_en_s0    <= 1'b0;

            vld_s1          <= 1'b0;
            phase_s1        <= 1'b0;
            center_mult_s1  <= {CENTER_MULT_W{1'b0}};

            vld_s2          <= 1'b0;
            phase_s2        <= 1'b0;
            acc_s2          <= {ACC_W{1'b0}};

            valid           <= 1'b0;
            dout            <= {OUT_W{1'b0}};

            for (k = 0; k < PHASE_TAPS_MAX; k = k + 1) begin
                sample_mem[k] <= {DIN_W{1'b0}};
            end
            for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                preadd_s0[k] <= {PREADD_W{1'b0}};
                mult_s1[k]   <= {MULT_W{1'b0}};
            end
        end
        else if (clear) begin
            odd_pending     <= 1'b0;
            launch_valid    <= 1'b0;

            vld_s0          <= 1'b0;
            phase_s0        <= 1'b0;
            center_data_s0  <= {DIN_W{1'b0}};
            center_en_s0    <= 1'b0;

            vld_s1          <= 1'b0;
            phase_s1        <= 1'b0;
            center_mult_s1  <= {CENTER_MULT_W{1'b0}};

            vld_s2          <= 1'b0;
            phase_s2        <= 1'b0;
            acc_s2          <= {ACC_W{1'b0}};

            valid           <= 1'b0;
            dout            <= {OUT_W{1'b0}};

            for (k = 0; k < PHASE_TAPS_MAX; k = k + 1) begin
                sample_mem[k] <= {DIN_W{1'b0}};
            end
            for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                preadd_s0[k] <= {PREADD_W{1'b0}};
                mult_s1[k]   <= {MULT_W{1'b0}};
            end
        end
        else if (ce) begin
            /*****************************************************
            >> 1) 当前相位是否发射有效计算
            *****************************************************/
            if (phase == 1'b0) begin
                launch_valid <= load;
                odd_pending  <= load;
            end
            else begin
                launch_valid <= odd_pending;
                odd_pending  <= 1'b0;
            end

            /*****************************************************
            >> 2) 输入延时线装载
            *****************************************************/
            if (load) begin
                sample_mem[0] <= din;
                for (k = 1; k < PHASE_TAPS_MAX; k = k + 1) begin
                    sample_mem[k] <= sample_mem[k-1];
                end
            end

            /*****************************************************
            >> 3) 第 0 级：预加寄存
            *****************************************************/
            vld_s0   <= (phase == 1'b0) ? load : odd_pending;
            phase_s0 <= phase;

            if ((phase == 1'b0) ? load : odd_pending) begin
                if (phase == 1'b0) begin
                    for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                        if (k < EVEN_PAIRS) begin
                            preadd_s0[k] <= sample_to_preadd(tap_data[k]) +
                                            sample_to_preadd(tap_data[EVEN_TAPS-1-k]);
                        end
                        else begin
                            preadd_s0[k] <= {PREADD_W{1'b0}};
                        end
                    end

                    if (EVEN_HAS_CENTER) begin
                        center_data_s0 <= tap_data[EVEN_PAIRS];
                        center_en_s0   <= 1'b1;
                    end
                    else begin
                        center_data_s0 <= {DIN_W{1'b0}};
                        center_en_s0   <= 1'b0;
                    end
                end
                else begin
                    for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                        if (k < ODD_PAIRS) begin
                            preadd_s0[k] <= sample_to_preadd(tap_data[k]) +
                                            sample_to_preadd(tap_data[ODD_TAPS-1-k]);
                        end
                        else begin
                            preadd_s0[k] <= {PREADD_W{1'b0}};
                        end
                    end

                    if (ODD_HAS_CENTER) begin
                        center_data_s0 <= tap_data[ODD_PAIRS];
                        center_en_s0   <= 1'b1;
                    end
                    else begin
                        center_data_s0 <= {DIN_W{1'b0}};
                        center_en_s0   <= 1'b0;
                    end
                end
            end
            else begin
                for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                    preadd_s0[k] <= {PREADD_W{1'b0}};
                end
                center_data_s0 <= {DIN_W{1'b0}};
                center_en_s0   <= 1'b0;
            end

            /*****************************************************
            >> 4) 第 1 级：乘法寄存
            *****************************************************/
            vld_s1   <= vld_s0;
            phase_s1 <= phase_s0;

            for (k = 0; k < PAIRS_MAX; k = k + 1) begin
                if (vld_s0) begin
                    if (phase_s0 == 1'b0) begin
                        if (k < EVEN_PAIRS) begin
                            mult_s1[k] <= preadd_s0[k] * coef_even[k];
                        end
                        else begin
                            mult_s1[k] <= {MULT_W{1'b0}};
                        end
                    end
                    else begin
                        if (k < ODD_PAIRS) begin
                            mult_s1[k] <= preadd_s0[k] * coef_odd[k];
                        end
                        else begin
                            mult_s1[k] <= {MULT_W{1'b0}};
                        end
                    end
                end
                else begin
                    mult_s1[k] <= {MULT_W{1'b0}};
                end
            end

            if (vld_s0) begin
                if (phase_s0 == 1'b0) begin
                    if (EVEN_HAS_CENTER && center_en_s0) begin
                        center_mult_s1 <= center_data_s0 * coef_even[EVEN_PAIRS];
                    end
                    else begin
                        center_mult_s1 <= {CENTER_MULT_W{1'b0}};
                    end
                end
                else begin
                    if (ODD_HAS_CENTER && center_en_s0) begin
                        center_mult_s1 <= center_data_s0 * coef_odd[ODD_PAIRS];
                    end
                    else begin
                        center_mult_s1 <= {CENTER_MULT_W{1'b0}};
                    end
                end
            end
            else begin
                center_mult_s1 <= {CENTER_MULT_W{1'b0}};
            end

            /*****************************************************
            >> 5) 第 2 级：累加寄存
            *****************************************************/
            vld_s2   <= vld_s1;
            phase_s2 <= phase_s1;
            acc_s2   <= sum_mult_comb;

            /*****************************************************
            >> 6) 输出寄存
            *****************************************************/
            valid <= vld_s2;
            if (vld_s2) begin
                dout <= acc_to_out(acc_s2);
            end
        end
        else begin
            valid <= 1'b0;
        end
    end

endmodule
