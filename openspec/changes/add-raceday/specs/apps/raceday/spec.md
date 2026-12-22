## Purpose

keiba-race-agent の当日処理(raceday)を Kubernetes クラスタ上の CronJob として動かし、ArgoCD で GitOps 管理する。Helm Chart は OCI レジストリから参照し、秘密情報は ESO + 1Password、状態は local PV に置く。

## ADDED Requirements

### Requirement: Helm チャートが OCI レジストリから参照されること

raceday の Helm チャートは OCI レジストリ `oci://ghcr.io/itk13201`(chart 名 `raceday`)から版を固定して参照され、kustomize の `--enable-helm` でレンダリングされること。チャートが作るすべてのリソースは namespace `raceday` に置かれること。

#### Scenario: kustomize build が OCI チャートをレンダリングする
- **WHEN** `kustomize build --enable-helm manifests/raceday/` を実行する
- **THEN** CronJob・ConfigMap・PersistentVolumeClaim と ExternalSecret がエラーなく出力され、すべてに `namespace: raceday` がある

#### Scenario: チャートが Secret を作らない
- **WHEN** values で `raceday.existingSecret: raceday-secret` を指定してレンダリングする
- **THEN** チャートの Secret は出力されず、CronJob は Secret `raceday-secret` を参照する

### Requirement: CronJob の起動を values で切り替えられること

CronJob は `Asia/Tokyo` のタイムゾーンで、values の `schedule` に従って起動し、values の `suspend` で起動を止められること。最初の配置では `suspend: true` であること。

#### Scenario: 最初の配置
- **WHEN** 最初の変更が master に入り ArgoCD が同期する
- **THEN** CronJob `raceday` は `suspend: true` で、自動では起動しない

#### Scenario: リハーサルの朝
- **WHEN** values の `suspend` を `false` にした commit が master に入る
- **THEN** CronJob が schedule のとおり2分おきに Job を作る

### Requirement: 秘密情報が ESO + 1Password で管理されること

Discord の Webhook URL(通常・エラー用)と clone 用の PAT は、1Password の vault `K8s-Secrets` の項目 `raceday-secret` から ESO 経由で Kubernetes の Secret `raceday-secret` として同期されること。キー名は `DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL`・`GITHUB_TOKEN` であること。秘密情報の平文をリポジトリに入れないこと。

#### Scenario: ExternalSecret が Secret を作る
- **WHEN** ExternalSecret が存在し、1Password Connect が稼働している
- **THEN** namespace `raceday` に Secret `raceday-secret` が3つのキーを持って作られる

#### Scenario: PAT の更新
- **WHEN** 1Password の `raceday-secret` の `GITHUB_TOKEN` を新しい PAT に変える
- **THEN** ESO の refreshInterval の後に Secret が更新され、次の Job の clone から新しい PAT が使われる

### Requirement: 状態が永続化されること

当日処理の状態(当日情報の累積・適用結果・送信済みの印・記録)を置く PVC は、`manual` storageClass の専用の PersistentVolume(`/mnt/hdd/data/k8s/pv/raceday/data`)にバインドされ、Job が終わっても残ること。

#### Scenario: PVC が専用の PV にバインドされる
- **WHEN** 同期の後に PVC の状態を見る
- **THEN** PVC は Bound で、PV `raceday-data-pv` にバインドされている

#### Scenario: Job をまたいで状態が残る
- **WHEN** 手動の Job を2回流す
- **THEN** 1回目の Job が PVC に書いた `day/`・`applied/`・`notified/` が2回目の Job から読め、起動通知は1回だけ届く

### Requirement: ArgoCD で自動同期されること

`manifests/raceday/` は ApplicationSet の `manifests/*` で自動検出され、Application `k8s-raceday` として master への push で同期されること。

#### Scenario: Application の自動生成
- **WHEN** `manifests/raceday/` を含む commit が master に入る
- **THEN** Application `k8s-raceday` が作られ、Synced・Healthy になる
