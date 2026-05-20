`timescale 1ns / 1ps
/***********************************************************
>> 模块名称：tb_ce_gen
>> 功能说明：
>>   ce_gen 结构自检 testbench。
>>
>> 验证内容：
>>   STAGES=7 时，各级 CE 按 x128 最高速率时间基准产生：
>>     ce_in[s]  周期 2^(STAGES-s) 拍
>>     ce_out[s] 周期 2^(STAGES-s-1) 拍
>>   最后一级 ce_out[6] 每拍有效。
>>
>> 注意：
>>   CE 是组合信号，时序模块会在 posedge 采样旧 cnt 对应的 CE。
>>   因此本 testbench 在 negedge 检查下一次 posedge 将被采样的 CE。
***********************************************************/
module tb_ce_gen;

    localparam integer STAGES = 7;

    reg clk;
    reg rstn;
    reg run;

    wire [STAGES-1:0] ce_in;
    wire [STAGES-1:0] ce_out;
    wire [STAGES-1:0] phase;

    integer cyc;
    integer err_cnt;
    integer s;
    integer in_period;
    integer out_period;
    integer expected_phase;

    ce_gen #(
        .STAGES(STAGES)
    ) dut (
        .clk    (clk),
        .rstn   (rstn),
        .run    (run),
        .ce_in  (ce_in),
        .ce_out (ce_out),
        .phase  (phase)
    );

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    task check_one_cycle;
        begin
            for (s = 0; s < STAGES; s = s + 1) begin
                in_period  = (1 << (STAGES - s));
                out_period = (1 << (STAGES - s - 1));

                if (ce_in[s] !== ((cyc % in_period) == 0)) begin
                    $display("ce_in[%0d] mismatch at cyc=%0d", s, cyc);
                    err_cnt = err_cnt + 1;
                end
                if (ce_out[s] !== ((cyc % out_period) == 0)) begin
                    $display("ce_out[%0d] mismatch at cyc=%0d", s, cyc);
                    err_cnt = err_cnt + 1;
                end

                expected_phase = (cyc / out_period) % 2;
                if (phase[s] !== expected_phase[0]) begin
                    $display("phase[%0d] mismatch at cyc=%0d", s, cyc);
                    err_cnt = err_cnt + 1;
                end
            end
        end
    endtask

    initial begin
        rstn = 1'b0;
        run  = 1'b0;
        cyc  = 0;
        err_cnt = 0;

        repeat (4) @(posedge clk);
        @(negedge clk);
        rstn = 1'b1;
        run  = 1'b1;

        repeat (256) begin
            #1;
            check_one_cycle();
            @(posedge clk);
            cyc = cyc + 1;
            @(negedge clk);
        end

        if (err_cnt == 0) begin
            $display("[PASS] tb_ce_gen passed.");
        end
        else begin
            $display("[FAIL] tb_ce_gen failed, err_cnt=%0d", err_cnt);
        end
        $finish;
    end

endmodule
