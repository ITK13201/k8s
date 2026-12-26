## Why

12/27(有馬記念当日)は PC を使えないため、keiba-race-agent の当日処理(raceday)を自宅 k8s の CronJob で2分おきに動かし、前日に push した評価 JSON への当日情報の反映・オッズ取得・期待値計算・Discord 通知を LLM なしで回す。12/26(土)のリハーサルまでに配置する必要がある。アプリ側(イメージ・Helm Chart)は keiba-race-agent の change `raceday-k8s` で作り、ghcr の OCI で公開する。既存の CalendarRabbit / gomi-no-hi と同じ構成(OCI の Helm + Kustomize + ArgoCD + ESO)を採用する。

## What Changes

- `ansible/inventory/group_vars/workers/main.yml` — PV のホストパス `/mnt/hdd/data/k8s/pv/raceday/data` を追加
- `manifests/namespaces/raceday.yaml` と `manifests/namespaces/kustomization.yaml` — Namespace `raceday` を追加
- `manifests/pv/raceday-data.yaml` と `manifests/pv/kustomization.yaml` — 当日処理の状態を置く PersistentVolume(HDD、1Gi、`manual`、Retain)を追加
- `manifests/raceday/` — `kustomization.yaml`(OCI の Helm `oci://ghcr.io/itk13201` の `raceday`)・`values.yaml`・`external-secret.yaml`(`raceday-secret` の3キー)を新規作成。Ingress は作らない(CronJob だけで外部からの入口が無い)
- `docs/design/raceday.md` — 配置の設計書を新規作成し、ルートの `CLAUDE.md` の設計書一覧に追記
- 最初は CronJob を `suspend: true` で配置し、12/26 の朝に `suspend: false` にする(values の変更)

## Capabilities

### New Capabilities

- `apps/raceday`: keiba-race-agent の当日処理(CronJob)の Kubernetes 配置。OCI の Helm Chart の参照、ESO + 1Password による秘密情報(Discord の Webhook URL・clone 用の PAT)、`manual` の local PV による状態の永続化、`suspend` による起動の切り替えを含む。

### Modified Capabilities

(なし)

## Impact

- **新規 Namespace**: `raceday`
- **新規 PersistentVolume**: 1Gi(HDD: `/mnt/hdd/data/k8s/pv/raceday/data`)
- **GHCR**: イメージ `ghcr.io/itk13201/raceday-runner:0.1.0`、Helm Chart `oci://ghcr.io/itk13201/raceday`(version `0.1.0`)。どちらも公開パッケージ(keiba-race-agent 側で公開)
- **1Password**: vault `K8s-Secrets` の項目 `raceday-secret`(`GITHUB_TOKEN`・`DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL`)。2026-12-23 に登録済み
- **外部アクセス**: Pod から github.com(clone)・www.jra.go.jp(当日情報とオッズ)・discord.com(通知)への HTTPS の外向き通信。内向きの入口は無い
- **Ansible**: workers の `server_setup_k8s_pv_dirs` に1行追加
- **master への push**: Chart とイメージを ghcr で公開した後、利用者の確認を得てから行う(push すると ArgoCD が同期する)
