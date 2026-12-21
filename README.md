# my_project
#后续的项目放在这个仓库中

## 企福 AI 工作台 Windows 基线

当前保留的版本是 **`1.0.0-r9-local`**（Windows x64）。原始 Setup 和 SHA-256 校验文件归档在 [GitHub 预发布 qifu-v1.0.0-r9-local](https://github.com/lai-zha/my_project/releases/tag/qifu-v1.0.0-r9-local)。

- [已安装版本的基线报告](qifu-stability/qifu-1.0.0-r9-local.baseline.json)记录构建标识、31 个关键文件的 SHA-256 和自动自检结果。
- [自检脚本](qifu-stability/Test-QifuBaseline.ps1)用于检查安装和重跑离线自检。
- [稳定性测试与迭代手册](qifu-stability/稳定性测试与迭代.md)记录业务回归、覆盖安装和回退用例。

当前自动自检已通过。干净环境全新安装、覆盖升级和业务回归仍待实测，因此这版以预发布归档。
