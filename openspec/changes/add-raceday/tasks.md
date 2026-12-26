## 1. 1Password シークレット(登録済み)

- [x] 1.1 1Password の vault `K8s-Secrets` に項目 `raceday-secret`(`GITHUB_TOKEN`・`DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL`)がある。確認: 2026-12-23 に利用者が登録し、PAT で `git ls-remote` が通り、2つの Webhook へのテスト送信が HTTP 204 だった(keiba-race-agent の change `raceday-k8s` のタスク 11.1)

## 2. Ansible PV ディレクトリ追加

- [x] 2.1 `ansible/inventory/group_vars/workers/main.yml` の `server_setup_k8s_pv_dirs` の HDD の節(`# HDD (/mnt/hdd/data/k8s/pv/)` の下、`calendarrabbit/mysql` の次)に `/mnt/hdd/data/k8s/pv/raceday/data` を追加する。確認: `ansible-lint ansible/inventory/group_vars/workers/main.yml` で新しい指摘が増えない(2026-12-23: 変更前からある2件(4行目・`server_setup_k8s_pv_dirs` のリストの字下げ)だけで、追加した行は既存の行と同じ形)
- [ ] 2.2 利用者の確認を得てから(または利用者に頼んで)`ansible-playbook playbooks/workers.yml --tags k8s_pv_dirs` を実行する。確認: `ssh k8s-worker01 'ls -la /mnt/hdd/data/k8s/pv/raceday/'` で `data` がある

## 3. Namespace マニフェスト追加

- [x] 3.1 `manifests/namespaces/raceday.yaml` を `calendarrabbit.yaml` と同じ形で作る。確認: `kubectl apply --dry-run=client -f manifests/namespaces/raceday.yaml` が通る
- [x] 3.2 `manifests/namespaces/kustomization.yaml` に `raceday.yaml` を追記する。確認: `kustomize build manifests/namespaces/` に Namespace `raceday` が出る

## 4. PersistentVolume マニフェスト追加

- [x] 4.1 `manifests/pv/raceday-data.yaml` を作る(名前 `raceday-data-pv`、label `target-app: raceday`、storageClass `manual`、1Gi、ReadWriteOnce、Retain、`local.path: /mnt/hdd/data/k8s/pv/raceday/data`、nodeAffinity は `calendarrabbit-mysql.yaml` と同じ)。確認: `kubectl apply --dry-run=client -f manifests/pv/raceday-data.yaml` が通る
- [x] 4.2 `manifests/pv/kustomization.yaml` に `raceday-data.yaml` を追記する。確認: `kustomize build manifests/pv/` に `raceday-data-pv` が出る

## 5. raceday マニフェスト作成(下書きは Chart の公開前に作る)

- [x] 5.1 `manifests/raceday/values.yaml` を作る(`fullnameOverride: raceday`、`image.repository: ghcr.io/itk13201/raceday-runner`・`image.tag: "0.1.0"`、`suspend: true`、`raceday.existingSecret: raceday-secret`、`persistence.enabled: true`・`storageClass: manual`・`size: 1Gi`・`volumeName: raceday-data-pv`。`raceday.config` は Chart の既定を使い、変える値だけを書く)。値の名前は公開された Chart の `helm show values oci://ghcr.io/itk13201/raceday --version 0.1.0` と照らす。確認: `yamlfmt manifests/raceday/values.yaml` で差分が出ない
- [x] 5.2 `manifests/raceday/external-secret.yaml` を作る(ExternalSecret `raceday-secret`、ClusterSecretStore `onepassword`、refreshInterval 1h、target `raceday-secret`(creationPolicy Owner)、3キーを `remoteRef.key: raceday-secret`・`property: <キー名>` で読む。`calendarrabbit` の external-secret.yaml と同じ形)。確認: `kubectl apply --dry-run=client -f manifests/raceday/external-secret.yaml` が通り、キーが3つある
- [x] 5.3 `manifests/raceday/kustomization.yaml` を作る(`namespace: raceday`、resources に `external-secret.yaml`、helmCharts に `name: raceday`・`repo: oci://ghcr.io/itk13201`・`version: 0.1.0`・`releaseName: raceday`・`namespace: raceday`・`valuesFile: values.yaml`・`valuesMerge: override`)。確認: Chart の公開後に `kustomize build --enable-helm manifests/raceday/` で CronJob・ConfigMap・PVC・ExternalSecret が出て、すべてに `namespace: raceday` があり、Secret(チャート生成)が無く、CronJob が `suspend: true`・`timeZone: Asia/Tokyo`、PVC の `volumeName` が `raceday-data-pv` である

## 6. OCI チャート可用性の確認

- [x] 6.1 keiba-race-agent 側で Chart `raceday` 0.1.0 とイメージ `raceday-runner:0.1.0` が公開され、ghcr のパッケージが公開になった後に、ログインしていない状態で確かめる。確認: `helm show chart oci://ghcr.io/itk13201/raceday --version 0.1.0` が Chart の情報を返し、`docker pull ghcr.io/itk13201/raceday-runner:0.1.0` が成功する

## 7. ArgoCD 自動検出の確認

- [ ] 7.1 ApplicationSet は `manifests/*` を自動検出するので追記は不要。6.1 の後に、利用者の確認を得てから master に push する。確認: `kubectl get application k8s-raceday -n argocd` があり、Synced・Healthy になる

## 8. デプロイ・動作確認

- [ ] 8.1 Secret が ESO で作られている。確認: `kubectl get secret raceday-secret -n raceday -o jsonpath='{.data}'` に `GITHUB_TOKEN`・`DISCORD_WEBHOOK_URL`・`DISCORD_ERROR_WEBHOOK_URL` の3キーがある(値は表示しない)
- [ ] 8.2 PVC が専用の PV にバインドされている。確認: `kubectl get pvc -n raceday` が Bound で、VOLUME が `raceday-data-pv`
- [ ] 8.3 CronJob が止まった状態で配置されている。確認: `kubectl get cronjob raceday -n raceday -o jsonpath='{.spec.suspend} {.spec.timeZone}'` が `true Asia/Tokyo`
- [ ] 8.4 手動の Job を1回流す(`kubectl create job --from=cronjob/raceday raceday-manual-1 -n raceday`)。確認: initContainer の clone が成功し、メインのコンテナが終了コード 0 で終わり、PVC に `day/`・`applied/`・`notified/` ができ(書き込みの権限エラーが無い)、スマホに起動通知が届く

## 9. 設計書作成

- [x] 9.1 `docs/design/raceday.md` を作り(構成・マニフェスト・シークレット・OCI の参照・PV・起動の切り替えと戻し方。`calendarrabbit.md` を参考に)、ルートの `CLAUDE.md` の設計ドキュメント一覧に追記する。確認: ファイルがあり、一覧にリンクがある

## Workflow follow-up

- 12/26 の朝に values の `suspend: false` を push する(利用者の確認の後。keiba-race-agent の `raceday-k8s` のタスク 12.2)。
- 12/28 以降、使わない日は `suspend: true` に戻す。
- 運用が落ち着いたら change をアーカイブする。
