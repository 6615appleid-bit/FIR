`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：tb_interp_main_repeat
>> 功能说明：
>>   interp_main 固定 7 级结构下的 x8 输出数据自检 testbench。
>>
>> 验证配置：
>>   STAGES=7、MAX_STAGES=7，按最终 x128 最高速率时间基准运行。
>>   cfg_interp_mode=1，选择 stage2 输出，对应 x8 输出模式。
>>   每一级使用 1 tap 单位系数：even=[1]，odd=[1]。
>>   因此被选中的 stage2 输出中，每个输入样点应重复 8 次。
>>
>> 输入序列：
>>   1, 2, 3, 4, 5
>>
>> 期望输出：
>>   1 重复 8 次，2 重复 8 次，...，5 重复 8 次。
***********************************************************/
module tb_interp_main_repeat;

    localparam integer STAGES      = 7;
    localparam integer MAX_STAGES  = 7;
    localparam integer DATA_W      = 24;
    localparam integer COEF_W      = 16;
    localparam integer ACC_W       = 48;
    localparam integer COEF_SHIFT  = 0;
    localparam integer NUM_IN      = 5;
    localparam integer OUT_RATIO   = 8;
    localparam integer EXPECT_LEN  = NUM_IN * OUT_RATIO;
    localparam integer EXPECT_GAP  = 16;
    localparam integer MAX_CYCLES  = 2000;

    reg clk;
    reg rstn;
    reg run;
    reg [1:0] cfg_interp_mode;

    reg  signed [DATA_W-1:0] din;
    reg                      din_valid;
    wire                     din_ready;

    wire signed [DATA_W-1:0] dout;
    wire                     dout_valid;
    wire                     dout_hold_valid;
    wire                     overflow;

    integer in_idx;
    integer out_idx;
    integer err_cnt;
    integer cyc;
    integer expected;
    integer last_valid_cyc;
    integer gap;

    interp_main #(
        .STAGES     (STAGES),
        .MAX_STAGES (MAX_STAGES),
        .DATA_W     (DATA_W),
        .COEF_W     (COEF_W),
        .ACC_W      (ACC_W),
        .COEF_SHIFT (COEF_SHIFT),
        .SATURATE   (1),

        .STAGE0_EVEN_TAPS (1),
        .STAGE0_ODD_TAPS  (1),
        .STAGE0_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE0_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE1_EVEN_TAPS (1),
        .STAGE1_ODD_TAPS  (1),
        .STAGE1_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE1_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE2_EVEN_TAPS (1),
        .STAGE2_ODD_TAPS  (1),
        .STAGE2_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE2_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE3_EVEN_TAPS (1),
        .STAGE3_ODD_TAPS  (1),
        .STAGE3_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE3_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE4_EVEN_TAPS (1),
        .STAGE4_ODD_TAPS  (1),
        .STAGE4_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE4_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE5_EVEN_TAPS (1),
        .STAGE5_ODD_TAPS  (1),
        .STAGE5_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE5_ODD_FILE  ("coeffs/demo_odd_center.hex"),

        .STAGE6_EVEN_TAPS (1),
        .STAGE6_ODD_TAPS  (1),
        .STAGE6_EVEN_FILE ("coeffs/demo_even_center.hex"),
        .STAGE6_ODD_FILE  ("coeffs/demo_odd_center.hex")
    ) dut (
        .clk             (clk),
        .rstn            (rstn),
        .run             (run),
        .cfg_interp_mode (cfg_interp_mode),
        .din             (din),
        .din_valid       (din_valid),
        .din_ready       (din_ready),
        .dout            (dout),
        .dout_valid      (dout_valid),
        .dout_hold_valid (dout_hold_valid),
        .overflow        (overflow)
    );

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    /***********************************************************
    >> 输入驱动
    >> 说明：
    >>   在 negedge 根据 din_ready 准备下一 posedge 要被采样的数据。
    ***********************************************************/
    always @(negedge clk or negedge rstn) begin
        if (!rstn) begin
            din       <= {DATA_W{1'b0}};
            din_valid <= 1'b0;
            in_idx    <= 0;
        end
        else if (run && din_ready && (in_idx < NUM_IN)) begin
            din       <= in_idx + 1;
            din_valid <= 1'b1;
            in_idx    <= in_idx + 1;
        end
        else begin
            din_valid <= 1'b0;
        end
    end

    /***********************************************************
    >> 输出检查
    ***********************************************************/
    always @(posedge clk) begin
        #1;
        if (rstn && run) begin
            if (overflow) begin
                $display("[FAIL] overflow asserted at cycle %0d", cyc);
                err_cnt = err_cnt + 1;
            end

            if (dout_valid) begin
                if (last_valid_cyc >= 0) begin
                    gap = cyc - last_valid_cyc;
                    if (gap != EXPECT_GAP) begin
                        $display("[FAIL] dout_valid gap=%0d, expected=%0d at cycle %0d", gap, EXPECT_GAP, cyc);
                        err_cnt = err_cnt + 1;
                    end
                end
                last_valid_cyc = cyc;

                expected = (out_idx / OUT_RATIO) + 1;
                if (dout !== expected) begin
                    $display("[FAIL] out_idx=%0d, dout=%0d, expected=%0d", out_idx, dout, expected);
                    err_cnt = err_cnt + 1;
                end
                out_idx = out_idx + 1;
            end
        end
    end

    /***********************************************************
    >> 主控流程
    ***********************************************************/
    initial begin
        rstn     = 1'b0;
        run      = 1'b0;
        cfg_interp_mode = 2'd1; // x8，固定 7 级结构下选择 stage2 输出
        err_cnt  = 0;
        out_idx  = 0;
        cyc      = 0;
        last_valid_cyc = -1;

        $dumpfile("sim/interp_main_repeat.vcd");
        $dumpvars(0, tb_interp_main_repeat);

        repeat (5) @(posedge clk);
        rstn = 1'b1;
        repeat (2) @(posedge clk);
        run  = 1'b1;

        while ((cyc < MAX_CYCLES) && (out_idx < EXPECT_LEN)) begin
            @(posedge clk);
            cyc = cyc + 1;
        end

        if (out_idx != EXPECT_LEN) begin
            $display("[FAIL] timeout: out_idx=%0d, expected_len=%0d", out_idx, EXPECT_LEN);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("[PASS] tb_interp_main_repeat passed. outputs=%0d", out_idx);
        end
        else begin
            $display("[FAIL] tb_interp_main_repeat failed. err_cnt=%0d, outputs=%0d", err_cnt, out_idx);
        end

        $finish;
    end

endmodule
