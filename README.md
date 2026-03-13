# TP 2 — Automatisation avec Ansible sur EC2

## Structure du projet

```
ansible/
├── ansible.cfg                          # Configuration Ansible (inventaire, clé SSH, roles_path)
├── inventory/
│   ├── hosts.yml                        # Inventaire des hôtes EC2 avec IP et variables
│   └── group_vars/
│       └── vault.yml                    # Secrets chiffrés avec Ansible Vault (AES-256)
├── playbooks/
│   └── deploy.yml                       # Playbook principal : applique le rôle docker sur ec2
└── roles/
    └── docker/
        ├── defaults/main.yml            # Variables par défaut (docker_compose_version, docker_user)
        ├── tasks/main.yml               # Tâches : installation Docker, Compose, Bench Security
        └── handlers/main.yml            # Handlers : démarrage service, activation boot, reset connexion
```

---

## Prérequis

- Ansible >= 2.14 installé (`ansible --version`)
- ansible-lint installé (`pipx install ansible-lint`)
- Instance EC2 Amazon Linux 2023 créée via Terraform (TP 1)
- Clé SSH configurée (`~/.ssh/id_ed25519`)
- Profil SSO AWS `tp-devsecops` configuré
- Python 3 installé sur le poste de travail

---

## Procédure de déploiement

### 1. Relancer l'infrastructure Terraform

```bash
cd ../terraform
aws sso login --profile tp-devsecops
terraform apply
# Noter l'IP publique affichée dans les outputs
```

> ⚠️ L'IP publique change à chaque `terraform apply`. Mettre à jour `inventory/hosts.yml`.

### 2. Mettre à jour l'inventaire

```yaml
# ansible/inventory/hosts.yml
all:
  children:
    ec2:
      hosts:
        <IP_PUBLIQUE>:
      vars:
        ansible_user: ec2-user
        ansible_python_interpreter: /usr/bin/python3
```

### 3. Exporter la configuration Ansible

```bash
export ANSIBLE_CONFIG=/chemin/vers/ansible/ansible.cfg
```

### 4. Tester la connectivité

```bash
ansible ec2 -m ping
```

Résultat attendu :
```
<IP> | SUCCESS => { "ping": "pong" }
```

### 5. Vérifier la syntaxe

```bash
ansible-playbook playbooks/deploy.yml --syntax-check
```

### 6. Exécuter le playbook

```bash
ansible-playbook playbooks/deploy.yml --ask-vault-pass
```

---

## Commandes de vérification post-déploiement

Se connecter à l'instance EC2 :

```bash
ssh -i ~/.ssh/id_ed25519 ec2-user@<IP_PUBLIQUE>
```

| Vérification | Commande | Résultat attendu |
|---|---|---|
| Version Docker | `docker --version` | Docker 25.0.x |
| Version Docker Compose | `docker-compose version` | v2.24.5 |
| Statut du service | `sudo systemctl status docker` | active (running) |
| Appartenance au groupe | `groups` | ec2-user ... docker |
| Exécution sans sudo | `docker ps` | Tableau vide, pas d'erreur |

---

## Test d'idempotence

Relancer le playbook une seconde fois sans modification :

```bash
ansible-playbook playbooks/deploy.yml --ask-vault-pass
```

Résultat attendu : `changed=0` sur toutes les tâches. Cela démontre qu'Ansible vérifie l'état actuel du système avant d'agir — si Docker est déjà installé et le service déjà démarré, aucune action n'est effectuée.

---

## Extrait du rapport Docker Bench Security

```
Docker Bench for Security v1.3.4
Initializing Fri Mar 13 15:30:13 UTC 2026

[INFO] 1 - Host Configuration
[WARN] 1.1  - Ensure a separate partition for containers has been created
[INFO] 1.4  - Ensure only trusted users are allowed to control Docker daemon
             * docker:x:992:ec2-user
[PASS] 2.2  - Ensure the logging level is set to 'info'
[PASS] 2.4  - Ensure insecure registries are not used
[PASS] 2.5  - Ensure aufs storage driver is not used
[PASS] 3.1  - Ensure that docker.service file ownership is set to root:root
[PASS] 3.15 - Ensure that Docker socket file ownership is set to root:docker
[PASS] 7.1  - Ensure swarm mode is not Enabled, if not needed

Checks: 74
Score: 13
```

Les avertissements (WARN) sur l'auditing et les namespaces sont normaux dans un contexte TP — ils nécessiteraient une configuration système supplémentaire en production.

---

## Problèmes rencontrés et solutions

### 1. AMI Ubuntu au lieu d'Amazon Linux 2023

**Problème :** `ansible ec2 -m ping` retournait `Permission denied (publickey)`. L'AMI statique dans Terraform correspondait à une image Ubuntu — l'utilisateur SSH par défaut est `ubuntu`, pas `ec2-user`.

**Solution :** Remplacement de l'AMI statique par un bloc `data` dynamique dans `terraform/main.tf` :

```hcl
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}
ami = data.aws_ami.al2023.id
```

### 2. ansible.cfg ignoré (répertoire world-writable)

**Problème :** Ansible refusait de lire `ansible.cfg` depuis un dossier Windows partagé via WSL.

**Solution :** Forcer la configuration via variable d'environnement :
```bash
export ANSIBLE_CONFIG=/chemin/vers/ansible/ansible.cfg
```

Et dans `.gitlab-ci.yml` :
```yaml
variables:
  ANSIBLE_ROLES_PATH: "ansible/roles"
```

### 3. Paquets docker-ce introuvables

**Problème :** Amazon Linux 2023 ne supporte pas les paquets `docker-ce` du dépôt CentOS.

**Solution :** Utiliser le paquet `docker` natif AL2023 via `dnf`, et remplacer `yum_repository` par `get_url` pour télécharger le fichier `.repo`.

### 4. Docker Bench Security échoue (daemon non démarré)

**Problème :** Les handlers s'exécutent en fin de play — Docker Bench tentait de s'exécuter avant que le service soit démarré.

**Solution :** Ajout d'une tâche explicite `ansible.builtin.service` avant le Bench Security pour démarrer et activer Docker immédiatement.

### 5. ansible-lint — conflit de packages dans l'image CI

**Problème :** `pip install ansible-lint` échouait dans l'image `cytopia/ansible:latest` à cause d'un conflit avec `packaging`.

**Solution :** Utilisation de l'image `python:3.11` pour le job lint, qui dispose d'un environnement Python propre.

### 6. Pipeline GitLab — compte non vérifié

**Problème :** Les runners partagés GitLab nécessitent une vérification du compte par numéro de téléphone.

**Solution :** Vérification du compte GitLab dans les paramètres utilisateur.

---

## Sécurité

| Bonne pratique | Implémentation |
|---|---|
| Pas de secrets en clair dans Git | Ansible Vault + `.gitignore` |
| Infrastructure versionnée | Playbooks et rôles dans GitLab |
| Analyse continue de la sécurité | Docker Bench Security intégré au rôle |
| Validation automatique du code | Pipeline GitLab CI (syntax-check + lint) |
| Principe du moindre privilège | `become` ciblé, groupe docker sans sudo global |
| Automatisation reproductible | Idempotence vérifiée (`changed=0` au 2ème run) |
| Agent-less | Ansible SSH sans agent permanent sur les cibles |