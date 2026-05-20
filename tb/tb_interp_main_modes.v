`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：tb_interp_main_modes
>> 功能说明：
>>   验证 interp_main 在 MAX_STAGES=7、STAGES=7 的最高速率时间基准下，
>>   x4 / x8 / x128 三种输出模式的 dout_valid 周期是否正确。
>>
>> 验证配置：
>>   1. 所有 stage 使用 1 tap 单位系数；
>>   2. cfg_interp_mode=0 时选择 stage1，dout_valid 周期应为 32 拍；
>>   3. cfg_interp_mode=1 时选择 stage2，dout_valid 周期应为 16 拍；
>>   4. cfg_interp_mode=2 时选择 stage6，dout_valid 周期应为 1 拍。
***********************************************************/
module tb_interp_main_modes;

    localparam integer STAGES      = 7;
    localparam integer MAX_STAGES  = 7;
    localparam integer DATA_W      = 24;
    localparam integer COEF_W      = 16;
    localparam integer ACC_W       = 48;
    localparam integer COEF_SHIFT  = 0;
    localparam integer MAX_CYCLES  = 8000;
    localparam integer CHECK_PULSE = 24;

    localparam [1:0] MODE_X4       = 2'd0;
    localparam [1:0] MODE_X8       = 2'd1;
    localparam [1:0] MODE_X128     = 2'd2;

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
    integer err_cnt;
    integer cyc;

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
    ***********************************************************/
    always @(negedge clk or negedge rstn) begin
        if (!rstn) begin
            din       <= {DATA_W{1'b0}};
            din_valid <= 1'b0;
            in_idx    <= 0;
        end
        else if (run && din_ready) begin
            din       <= in_idx + 1;
            din_valid <= 1'b1;
            in_idx    <= in_idx + 1;
        end
        else begin
            din_valid <= 1'b0;
        end
    end

    /***********************************************************
    >> 单模式检查任务
    ***********************************************************/
    task run_one_mode;
        input [1:0] mode;
        input integer expected_gap;
        input [8*16-1:0] mode_name;

        integer valid_cnt;
        integer last_valid_cyc;
        integer gap;
        begin
            $display("[INFO] checking mode %0s, expected dout_valid gap = %0d cycles", mode_name, expected_gap);

            rstn            = 1'b0;
            run             = 1'b0;
            cfg_interp_mode = mode;
            din             = {DATA_W{1'b0}};
            din_valid       = 1'b0;
            in_idx          = 0;
            cyc             = 0;
            valid_cnt       = 0;
            last_valid_cyc  = -1;

            repeat (8) @(posedge clk);
            rstn = 1'b1;
            repeat (4) @(posedge clk);
            run  = 1'b1;

            while ((cyc < MAX_CYCLES) && (valid_cnt < CHECK_PULSE)) begin
                @(posedge clk);
                #1;
                cyc = cyc + 1;

                if (overflow) begin
                    $display("[FAIL] overflow asserted in mode %0s at cyc=%0d", mode_name, cyc);
                    err_cnt = err_cnt + 1;
                end

                if (dout_valid) begin
                    if (last_valid_cyc >= 0) begin
                        gap = cyc - last_valid_cyc;
                        if (gap != expected_gap) begin
                            $display("[FAIL] mode %0s dout_valid gap=%0d, expected=%0d, cyc=%0d", mode_name, gap, expected_gap, cyc);
                            err_cnt = err_cnt + 1;
                        end
                    end
                    last_valid_cyc = cyc;
                    valid_cnt = valid_cnt + 1;
                end
            end

            if (valid_cnt < CHECK_PULSE) begin
                $display("[FAIL] mode %0s timeout: valid_cnt=%0d", mode_name, valid_cnt);
                err_cnt = err_cnt + 1;
            end
            else begin
                $display("[PASS] mode %0s dout_valid period check passed.", mode_name);
            end

            run = 1'b0;
            repeat (8) @(posedge clk);
        end
    endtask

    /***********************************************************
    >> 主控流程
    ***********************************************************/
    initial begin
        err_cnt = 0;

        $dumpfile("sim/interp_main_modes.vcd");
        $dumpvars(0, tb_interp_main_modes);

        run_one_mode(MODE_X4,   32, "x4");
        run_one_mode(MODE_X8,   16, "x8");
        run_one_mode(MODE_X128,  1, "x128");

        if (err_cnt == 0) begin
            $display("[PASS] tb_interp_main_modes passed.");
        end
        else begin
            $display("[FAIL] tb_interp_main_modes failed. err_cnt=%0d", err_cnt);
        end

        $finish;
    end

endmodule
