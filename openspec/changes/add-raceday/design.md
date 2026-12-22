## Context

- クラスタには ESO + 1Password Connect(ClusterSecretStore `onepassword`)・ArgoCD(ApplicationSet が `manifests/*` を検出、prune 有効)が稼働している。CalendarRabbit / gomi-no-hi が OCI の Helm + Kustomize + ESO の形で動いており、それを踏襲する。
- アプリ側は keiba-race-agent の `raceday/charts/raceday/`(change `raceday-k8s`。MoneyRabbit の Chart に合わせた形)。部品は CronJob 1つ。
  - `cronjob.yaml`: initContainer が同じイメージの `raceday-clone` で `git clone --depth 1`(PAT は Secret の `GITHUB_TOKEN` を initContainer にだけ渡す)、メインのコンテナが `python3 -m raceday`。`timeZone: Asia/Tokyo`・`concurrencyPolicy: Forbid`・`suspend`(既定 true)・`backoffLimit: 0`。非 root・`readOnlyRootFilesystem`・`fsGroup`
  - `configmap.yaml`: values の `raceday.config` を `config.json` に書き出す
  - `pvc.yaml`: `persistence.enabled` のとき PVC(`persistence.size`・`persistence.storageClass`)
  - `secret.yaml`: `raceday.existingSecret` が空のときだけ(本番は使わない)
  - すべてのテンプレートが `namespace: {{ .Release.Namespace }}` を持つ(kustomize 5.8.1 の `helmCharts` で namespace が効かない問題を Chart 側で解決済み。`manifests/CLAUDE.md`)
- 1Password の項目 `raceday-secret`(`GITHUB_TOKEN`・`DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL`)は 2026-12-23 に登録済み。
- 日程: 12/24 に計画と `manifests/raceday/` の下書き、Chart とイメージの公開(keiba-race-agent 側)の後に master へ push、12/26 朝に `suspend: false`。

## Goals / Non-Goals

**Goals:**
- CronJob を最初は止めた状態で配置し、手動の Job で clone・PVC・通知を確かめてから起動を有効にする。
- 当日に PC なしで止められる経路を残す(アプリ側の `control.json`。こちらの values の `suspend` は PC がある時の手段)。

**Non-Goals:**
- Ingress・Service(外から入る口は作らない)。MCP サーバー(keiba-race-agent の別 change)。
- Renovate による Chart の自動更新(0.x のため手動)。
- 監視・アラート(失敗はアプリが Discord に通知する)。

## Decisions

### Chart は OCI から版を固定して参照する

`helmCharts` で `repo: oci://ghcr.io/itk13201`・`name: raceday`・`version: 0.1.0`・`releaseName: raceday`・`namespace: raceday`・`valuesFile: values.yaml`。CalendarRabbit と同じ。イメージの tag は Chart の `appVersion` と同じ値を values に明示する(Chart 側の決まり)。

### リソース名は `fullnameOverride: raceday`

releaseName と chart 名が同じため、既定では `raceday-raceday` になる。CalendarRabbit と同じく `fullnameOverride` で CronJob・PVC・ConfigMap の名前を `raceday` に固定する(手動の Job を `kubectl create job --from=cronjob/raceday` で作れるように)。

### Secret は ExternalSecret 1つ(3キー)

| k8s の Secret | 1Password の項目 | キー |
|---|---|---|
| `raceday-secret` | `raceday-secret` | `GITHUB_TOKEN`・`DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL` |

values で `raceday.existingSecret: raceday-secret` を指定し、Chart に Secret を作らせない。PAT と通知先を同じ Secret にまとめるのはアプリ側の決定(PAT は initContainer にだけ渡る)。refreshInterval は他と同じ 1h。

### PV は HDD の専用 PV に `volumeName` で固定する

- 置き場所は HDD(`/mnt/hdd/data/k8s/pv/raceday/data`)。書き込みは2分おきに数 KB で、SSD は不要。容量は 1Gi(日付ごとのフォルダで数年分)。
- `manual` の PV は selector なしで「Available な PV のどれか」にバインドされるため、ほかのアプリの未使用 PV と取り違える恐れがある(CalendarRabbit の design でも注意している)。raceday の Chart は `persistence.volumeName` を持たせ(アプリ側の `raceday-k8s` で追加)、values で `raceday-data-pv` を指定して確実に専用の PV にバインドする。
  - 代案: PV に label を付けて PVC の selector で選ぶ → Chart に selector の値を足す点は同じで、名前で固定するほうが単純。
- PV の `nodeAffinity` は CalendarRabbit の PV と同じ書き方(worker は1台)。

### PV のディレクトリの持ち主

Pod は非 root で動き、`fsGroup` で PVC に書く。local PV は kubelet が `fsGroup` で持ち主を変えるが、手動の Job で書き込めることを確かめる。書けなければ Ansible の `server_setup_k8s_pv_dirs` の作り方(持ち主・mode)を見直す。

### Ingress は作らない

CronJob は外向きの HTTPS(github.com・www.jra.go.jp・discord.com)だけを使い、内向きの入口が無い。Tailscale Ingress は不要。

## Risks / Trade-offs

- [Chart・イメージの公開前に master に push すると、ArgoCD が Chart を取れずに同期が失敗する] → push は keiba-race-agent 側で `raceday-v0.1.0` と `v0.1.0` を公開し、ghcr のパッケージを公開にして、認証なしの `helm show chart` を確かめた後に、利用者の確認を得てから行う。
- [PAT の期限切れで clone が失敗する] → アプリがエラー通知を送る(同じ日に1回)。1Password の値を変えれば ESO が Secret を更新する(最大 1h。急ぐときは ExternalSecret の annotation で即時の更新)。
- [ArgoCD の prune で PVC が消える] → PV は `Retain`。PVC が消えても PV のデータは残り、`claimRef` を外せば再びバインドできる(`manifests/CLAUDE.md`)。
- [CronJob の Job の履歴が増える] → Chart の `successfulJobsHistoryLimit`・`failedJobsHistoryLimit` で抑える(既定値は Chart 側)。

## Migration Plan

1. Ansible で PV のディレクトリを作る(利用者の確認の後に実行)。
2. keiba-race-agent 側で Chart とイメージを公開し、OCI の Chart を認証なしで取れることを確かめる。
3. 利用者の確認を得て master に push → ArgoCD が `k8s-raceday` を作り同期(`suspend: true`)。
4. `kubectl create job --from=cronjob/raceday raceday-manual-1 -n raceday` で clone・PVC・起動通知を確かめる。
5. 12/26 朝に values の `suspend: false` を push(利用者の確認の後)。
6. 戻し方: values の `suspend: true` か、Chart の `version`・`image.tag` を前の版に戻して push。当日の PC なしの停止はアプリの `control.json`。12/28 以降、使わない日は `suspend: true` に戻す。
