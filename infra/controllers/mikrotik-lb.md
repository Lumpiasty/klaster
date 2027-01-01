# mikrotik-lb operator

Lives in `infra/` (not `apps/`): it is a connectivity controller, alongside
Cilium and nginx-ingress. The HelmRelease is in
`infra/controllers/mikrotik-lb.yaml`; the RouterOS API secret is in
`infra/configs/mikrotik-lb-secret.yaml`. The `MikrotikRouter` CR lives in
its own Flux Kustomization (`cluster/mikrotik-lb.yaml`, path
`infra/mikrotik-lb/`) with `dependsOn: infra`, because the CRD is
installed by the HelmRelease and cannot be validated in the same batch
as the CR.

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

Rollout in progress: router playbook is being applied; cluster side is
pending the Flux manifest push below.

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
restriction (pre-existing, used by Ansible). Leaving it untouched.

## 3. Cluster (Flux)

Commit and push, then:

```sh
flux reconcile kustomization flux-system --with-source   # picks up cluster/mikrotik-lb.yaml
flux reconcile kustomization infra --with-source        # HelmRelease installs the CRD
# `mikrotik-lb` dependsOn infra, so it reconciles once infra is Ready:
flux get kustomizations
kubectl get crd mikrotikrouters.mikrotiklb.lumpiasty.xyz
kubectl -n mikrotik-lb get helmrelease,pods,vaultstaticsecret,secret,mikrotikrouter
kubectl -n mikrotik-lb logs deploy/mikrotik-lb
```

The operator talks to the plain RouterOS API on `192.168.1.1:8728`
(`useSSL: false`, `plaintextLogin: true`); the router enables the `api`
service and the input firewall accepts 8728 from `vlan4` only. API-SSL
stays enabled for Ansible from the management network.

## 4. Smoke test

Deploy a test Service with the new class and confirm `EXTERNAL-IP` is the
public IPv4 / a `2001:470:61a3:410::/120` address and that
`/ip firewall nat print chain=LB` shows the dst-nat rules. Then delete it.

## Rollback

Delete the `MikrotikRouter` (operator prunes its `LB` rules) and remove
`cluster/mikrotik-lb.yaml`, `infra/mikrotik-lb/`, `controllers/mikrotik-lb.yaml`
and `configs/mikrotik-lb-secret.yaml` (`prune: true` removes the release).
Re-run the router playbook after removing the LB jumps if the router config
itself is to be reverted.
