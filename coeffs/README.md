# coeffs

- `demo_even_center.hex` / `demo_odd_center.hex`：1 tap 单位系数，用于结构自检。`COEF_SHIFT=0` 时，每级 x2 的 even/odd 输出都等于输入，因此 STAGES=N 时输出应为每个输入重复 `2^N` 次。
- `stage0_even_hex.txt` / `stage0_odd_hex.txt`：从你上传的原 core 工程中保留的 119 tap 拆分系数，even=60 tap，odd=59 tap，适合单级 stage0 继续做冲激响应验证。

实际工程中，不同 stage 可以在 `interp_main` 参数中分别指定 `STAGEx_EVEN_FILE` / `STAGEx_ODD_FILE` 和 tap 数。
