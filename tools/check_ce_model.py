#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
功能：
  对 ce_gen 的数学规律做轻量级离线检查。

输入参数：
  无。脚本内部默认检查 STAGES=1..8。

输出：
  检查通过时打印 PASS；失败时抛出 AssertionError。

说明：
  该脚本不是 RTL 仿真的替代品；它用于在没有 iverilog/Vivado 的环境中
  快速确认 CE/phase 公式没有写错。
"""

def ce_values(stages: int, cnt: int):
    ce_in = []
    ce_out = []
    phase = []
    for s in range(stages):
        in_div_log2 = stages - s
        out_div_log2 = stages - s - 1
        ce_in.append((cnt % (1 << in_div_log2)) == 0)
        if out_div_log2 == 0:
            ce_out.append(True)
            phase.append((cnt >> 0) & 1)
        else:
            ce_out.append((cnt % (1 << out_div_log2)) == 0)
            phase.append((cnt >> out_div_log2) & 1)
    return ce_in, ce_out, phase


def main():
    for stages in range(1, 9):
        period = 1 << stages
        for cnt in range(period * 4):
            ce_in, ce_out, phase = ce_values(stages, cnt)
            for s in range(stages):
                assert ce_in[s] <= ce_out[s], (stages, cnt, s, "ce_in must be subset of ce_out")
                if ce_in[s]:
                    assert phase[s] == 0, (stages, cnt, s, "ce_in must occur at even phase")
                expected_in_period = 1 << (stages - s)
                assert ce_in[s] == (cnt % expected_in_period == 0)
                if s == stages - 1:
                    assert ce_out[s]
                else:
                    expected_out_period = 1 << (stages - s - 1)
                    assert ce_out[s] == (cnt % expected_out_period == 0)
    print("[PASS] CE model check passed for STAGES=1..8")


if __name__ == "__main__":
    main()
