# deploy/ 说明

这里是服务器部署文件的备份，与平台代码一起放在 `custom/subpath` 分支管理。

| 文件 | 服务器上的位置 |
|---|---|
| `docker-compose.yml`、`.env.example`、`deploy.sh` | `/opt/museapi-video/` |
| `docker/Dockerfile.platform`、`docker/Dockerfile.upstream` | `/opt/museapi-video/docker/` |
| `nginx-museapi-video.conf` | 参考文件，已失效（现走 80 端口子路径，见 nginx 配置） |
| `DEPLOY-README.md`、`AUDIT.md` | 部署说明与仓库审计 |
| `BUILD-FIX-2026-12-10.md`、`SUBPATH-2026-12-10.md`、`subpath.patch` | 构建修复与子路径改造记录 |

注意：`deploy.sh` 里写的是服务器路径（`./repo`、`./docker/...`），在仓库里直接跑会找不到路径；它是按服务器 `/opt/museapi-video/` 的布局写的，恢复部署时把文件拷回对应位置再跑。

生产 nginx 子路径配置在服务器 `/etc/nginx/conf.d/nexus-hub.conf` 里（备份见 `/tmp/nginx-conf-bak-20261210-subpath`），不在本仓库。
