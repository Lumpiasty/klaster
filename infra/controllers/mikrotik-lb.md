# mikrotik-lb operator

Lives in `infra/` (not `apps/`): it is a connectivity controller, alongside
Cilium and nginx-ingress. The HelmRelease is in
`infra/controllers/mikrotik-lb.yaml`; the `MikrotikRouter` CR and the
RouterOS API secret are in `infra/configs/mikrotik-lb-{router,secret}.yaml`.

Flux deployment of the [mikrotik-lb](https://gitea.lumpiasty.xyz/Lumpiasty/mikrotik-lb)
operator (chart `mikrotik-lb` 0.1.0 from the Gitea Helm repo). It manages
RouterOS `dst-nat` rules in the operator-owned `LB` chain for Kubernetes
Services with `spec.loadBalancerClass: mikrotik-lb` only
(`defaultLBClass: false`) — existing Cilium-managed LoadBalancers
(`10.44.0.0/16`, `2001:470:61a3:400::/112`) and static dst-nat rules are
left alone. IPv4 is taken from `pppoe-gpon` (dynamic PPPoE address);
IPv6 addresses are allocated from `2001:470:61a3:410::/120`, deliberately
outside Cilium's LB pool. Prerequisites are met natively: Cilium BGP
announces ClusterIPs to the router, so dst-nat targets are reachable.

## Status

Prepared, **not applied**. Nothing has been pushed, no Flux reconcile or
Ansible run has been done. The steps below are the remaining rollout.

## 1. Credentials (one-time, manual)

Generate a dedicated operator user (do **not** reuse the `full`-group
Ansible user from `secret/routeros_api`):

```sh
export VAULT_TOKEN=...   # root or a token with kv write on secret/mikrotik-lb
bao kv put secret/mikrotik-lb username=mikrotik-lb password='<generate one>'
```

Sync the new Vault policy (`vault/policy/mikrotik-lb.hcl`) and Kubernetes
auth role (`vault/kubernetes-auth-roles/mikrotik-lb.yaml`):

```sh
python3 utils/synchronize-vault.py   # requires VAULT_ADDR + token
```

## 2. Router (Ansible)

Applies the `kubernetes` API user/group, the `dstnat -> LB` jumps
(IPv4 + IPv6) and `vlan4 -> vlan4` hairpin masquerade. The operator owns
chain `LB` only — never edit it by hand.

```sh
cd ansible
ansible-playbook playbooks/routeros.yml --check   # review first
ansible-playbook playbooks/routeros.yml
```

Note: the IPv4 input rule for API-SSL (8729) still has no `in-interface`
restriction (pre-existing). Tightening it to `vlan4`/`bridge1` would be
safer, but was left untouched here.

## 3. Cluster (Flux)

Commit and push, then (the first reconcile can fail on `MikrotikRouter`
before the chart's CRD lands — retry once the CRD exists):

```sh
flux reconcile kustomization infra --with-source
kubectl get crd mikrotikrouters.mikrotiklb.lumpiasty.xyz
kubectl -n mikrotik-lb get helmrelease,pods,vaultstaticsecret,secret,mikrotikrouter
kubectl -n mikrotik-lb logs deploy/mikrotik-lb
```

Verify the operator can reach the router over API-SSL from `vlan4`
(`plaintextLogin: true` is used over TLS; if the first run logs login
failures, try `plaintextLogin: false`).

## 4. Smoke test

Deploy a test Service with the new class and confirm `EXTERNAL-IP` is the
public IPv4 / a `2001:470:61a3:410::/120` address and that
`/ip firewall nat print chain=LB` shows the dst-nat rules. Then delete it.

## Rollback

Delete the `MikrotikRouter` (operator prunes its `LB` rules) and remove
`controllers/mikrotik-lb.yaml` and `configs/mikrotik-lb-{router,secret}.yaml`
from `infra/kustomization.yaml` (`prune: true` removes the release). Re-run
the router playbook after removing the LB jumps if the router config itself
is to be reverted.
