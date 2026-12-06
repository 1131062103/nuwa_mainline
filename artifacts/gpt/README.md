# GPT 快照（2026-12-04）

- `nuwa-primary-gpt-20261204.bin`：主 GPT（LBA1–5，4 KiB 扇区）
- `nuwa-backup-gpt-20261204.bin`：备份 GPT（LBA124331003–007）
- `verify.txt`：`tools/partition/verify-gpt.py` 的校验输出
- `SHA256SUMS`

这两个文件只包含分区表，不包含文件系统数据。恢复命令见 [../../docs/partitions.md](../../docs/partitions.md)。
