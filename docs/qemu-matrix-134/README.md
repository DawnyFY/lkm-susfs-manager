# QEMU 矩阵（1.3.4-dev 重建产物，2026-12-02）

8 个 KMI、每份 16 项 guest 断言，全部 PASS。被测字节即 module/lib/fork/ 下的产物本身
（inputs.json 记录 size/sha256，与产物逐一对应）。

- Loader: /root/kb/qemu-fix/loader（静态 AArch64，68,136 B，
  sha256 5b539758471c909ab46e348455f0d553fa4716a549869619e0f053d2d3cd4ffd）
- 上游 loader 源码: susfs4ksu-lkm-484562df2012c051954d0033a91d76fbe45d2cca/tools/susfs_insmod.c
  （sha256 40e7e8c204b2e305abbae38a87993fa9ce6cb2a41ff1a1bb77322ac85fcd7797）
- 每份目录内含 verdict.txt、inputs.json、assertions.txt
- 内核镜像取自各自构建树的 arch/arm64/boot/Image（哈希见 inputs.json）

| KMI | 产物大小 | sha256(前16) | 断言 |
|---|---|---|---|
| android12-5.10 | 748592 | 07e2ead5fa244675 | 16/16 PASS |
| android13-5.10 | 748592 | 4b69e4cd7d8a3c21 | 16/16 PASS |
| android13-5.15 | 679552 | f2a2a3bfb67cc108 | 16/16 PASS |
| android14-5.15 | 680912 | b430cc09407fb64e | 16/16 PASS |
| android14-6.1 | 851984 | ec8956fd99b519c3 | 16/16 PASS |
| android15-6.6 | 815184 | 9aed582fe5965f68 | 16/16 PASS（另有真机验证） |
| android16-6.12 | 822992 | 2287dd79dcc19c18 | 16/16 PASS |
| android17-6.18 | 843384 | f1b30272a46f0a2d | 16/16 PASS |

限制同前：本地测试内核上的加载与隐藏行为验证，不等价于各厂商设备/GKI ABI 验收；
除 6.6 之外的 7 份仍无真机加载记录。
