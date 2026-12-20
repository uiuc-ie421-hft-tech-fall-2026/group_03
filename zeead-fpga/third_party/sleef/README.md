# SLEEF attribution

`tools/sleef_exp_contract.py` and `rtl/fp32_exp_negative.sv` adapt the FP32 `xexpf` algorithm and constants from
SLEEF commit `5a1d179df9cf652951b59010a2d2075372d67f68`, the submodule pinned by
PyTorch 2.8.0 (PyTorch commit `a1cb3cc05d46d198467bebbb6e8fba50a325d4e7`).

Copyright Naoki Shibata and contributors 2010–2024. Distributed under the
[Boost Software License, Version 1.0](LICENSE.txt).

Upstream source files inspected (read-only):

- https://github.com/shibatch/sleef/blob/5a1d179df9cf652951b59010a2d2075372d67f68/src/libm/sleefsimdsp.c
- https://github.com/shibatch/sleef/blob/5a1d179df9cf652951b59010a2d2075372d67f68/src/common/misc.h
- https://github.com/shibatch/sleef/blob/5a1d179df9cf652951b59010a2d2075372d67f68/src/arch/helperavx512f.h

The standalone FMA RTL is this project's implementation of IEEE-754 arithmetic;
it does not copy the SLEEF vector helper implementation.
