<!--
SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Utopia OS

Immagine [bootc](https://containers.github.io/bootc/) basata su Debian 13
Trixie, pensata per chi sviluppa con agenti AI in loop.

L'idea in una riga: **un loop di agenti impazzito non deve mai congelare il
desktop, e recuperare da un run distruttivo deve essere ovvio.**

> **Stato: in costruzione.** Non esiste ancora un'immagine avviabile. Al
> momento il repo contiene l'ambiente di build e i gate di verifica. Vedi
> [Stato di avanzamento](#stato-di-avanzamento).

---

## Disambiguazione

Questo progetto **non ha alcun rapporto** con:

- **utopia-os.org** e l'organizzazione GitHub `utopia-os`, strumenti p2p
  decentralizzati sotto GPL-3.0
- **utopiaos.github.io**
- **Utopia p2p**, ecosistema p2p con browser e messaggistica
- **Utopia Project** dell'Universita' di Heidelberg

Settori diversi, nessuna affiliazione, nessuna continuita' di codice. Il nome
coincide, il progetto no. Questo repo vive sotto un account personale e usa lo
slug `Utopia-OS`; l'organizzazione `utopia-os` e' di altri e non e' stata
richiesta.

Basato su Debian GNU/Linux. **Non affiliato ne' approvato dal progetto
Debian.** DEBIAN e' un marchio registrato di Software in the Public Interest,
Inc. Vedi [NOTICE](NOTICE).

---

## Cosa fa, concretamente

**Le risorse degli agenti sono separate da quelle della sessione.**
`agents.slice` prende un `CPUWeight` basso e un `MemoryHigh` limitato,
`interactive.slice` ha priorita' garantita. L'obiettivo e' misurato, non
dichiarato: 40 processi in busy loop dentro `agents.slice` non devono portare
la latenza di input sopra i 100 ms (gate L3.5).

**Snapshot e rollback per singola cartella di progetto.** `agentctl` fa
snapshot btrfs di `~/work/<progetto>`, non dell'intero sistema. Sono due
meccanismi distinti e non vanno confusi: il rollback `bootc` riguarda l'OS,
`agentctl` riguarda i repository.

**Zram invece dello swap su disco.** I carichi agentici fanno picchi brevi e
violenti; zram li assorbe senza consumare cicli di scrittura sull'SSD.

**I progetti stanno in `~/work/<progetto>`.** Il file manager si apre li',
`work/README.md` spiega la convenzione in dieci righe, e nessuna cartella di
progetto e' nascosta dietro percorsi non ovvi.

**Nessun CLI AI e' preinstallato.** `aitools` li installa al primo avvio dalle
fonti ufficiali, con le credenziali nel keyring di sistema via libsecret. Mai
in `.bashrc`, mai in un file versionato.

## Baseline hardware

**x86-64-v3**: Intel 10a generazione e successive, AMD Zen 2 e successive.
AVX-512 non e' un requisito e non lo diventera': e' presente su Ice Lake, e'
assente su Comet Lake ed e' disabilitato da Intel dalla 12a generazione. Per
hardware piu' vecchio esiste il profilo `light` su x86-64-v2.

## Come si costruisce

Tutto passa dall'ambiente di build, che contiene podman, buildah, QEMU,
shellcheck, gitleaks, reuse e i validatori di schema a versioni fissate.

    docker build -t utopia-build -f docker/Dockerfile.build .

    docker volume create utopia-containers

    docker run --rm -it --privileged \
      --device /dev/kvm \
      --ulimit nofile=20000:20000 \
      -v utopia-containers:/var/lib/containers \
      -v "$PWD":/work -w /work \
      utopia-build

Dentro, i gate:

    tests/run-gate.sh L1        # deterministico: build, lint, schema, golden
    tests/run-gate.sh L2        # regole: dimensione, denylist, segreti, licenze
    tests/run-gate.sh L1 L2     # in sequenza

I tre argomenti di `docker run` non sono decorativi, e ognuno corrisponde a un
modo preciso in cui i gate fallirebbero senza:

`-v utopia-containers:/var/lib/containers` conserva lo storage di podman fra
un'esecuzione e l'altra. Senza, l'immagine costruita da L1.1 svanisce con il
container e L2.1, L2.2 e L2.6 la cercano invano — un fallimento che sembra un
problema dell'immagine e invece e' un problema dell'invocazione.

`--ulimit nofile=20000:20000` esiste perche' podman prova a impostare
`RLIMIT_NOFILE` a 1048576: dentro un container con un limite piu' basso
`setrlimit` fallisce e crun non parte.

`--privileged` serve a podman annidato e a bootc-image-builder.

`--device /dev/kvm` non e' decorativo: senza KVM il boot in QEMU del gate L3
e' emulato e i tempi misurati non significano niente. Su una macchina senza
KVM i gate L1 e L2 girano comunque.

## I cinque livelli di verifica

Il progetto si costruisce dentro un loop di verifica a livelli crescenti di
costo e di incertezza.

| Gate | Cosa misura | Chi decide |
|------|-------------|------------|
| **L1** | Deterministico: exit code, schema, golden file, `systemd-analyze verify`, esecuzione reale dei sottocomandi | il codice |
| **L2** | Regole sull'artefatto: dimensione, denylist, segreti, licenze | il codice |
| **L3** | Verita' terrena: la VM viene davvero avviata e davvero misurata | la macchina |
| **L4** | Un secondo modello giudica l'esperienza d'uso su rubric | un modello |
| **L5** | Checkpoint umano | una persona |

Due proprieta' non negoziabili di questo impianto:

**I gate non si truccano.** Soglie, test, golden file e rubric non si toccano
per far passare un gate. Se un gate fallisce, si corregge l'immagine, non il
metro. Se una soglia sembra sbagliata si documenta in `ESCALATION.md` e la
decisione passa a L5.

**L4 puo' solo bloccare, mai promuovere.** Un modello che giudica non e'
verita' terrena. L1, L2 e L3 sono l'unico ciclo che si chiude senza una
persona.

## Struttura

    Containerfile              immagine bootc, base debian:trixie-slim
    profiles/                  dev (default), sec (distrobox), light (x86-64-v2)
    system/                    slice, sysctl, zram, sottovolumi btrfs
    ux/                        /etc/skel, TUI di benvenuto, xdg-user-dirs
    bin/                       agentctl, aitools, doctor
    tests/                     l1_deterministic, l2_rules, l3_groundtruth,
                               l4_judge, golden
    docker/Dockerfile.build    ambiente di build e verifica
    LOOP-STATE.json            stato del loop, lo rende riprendibile

## Stato di avanzamento

- [x] Ambiente di build verificato (podman, QEMU, shellcheck, gitleaks, reuse)
- [x] Gate L1 e L2 scritti e verificati come falsificabili su repo vuoto
- [x] Containerfile che supera L1, **tranne L1.2** — vedi
      [ESCALATION.md](ESCALATION.md) E1: bootc non e' installabile su Debian 13
- [x] `system/` completo: slice, sysctl, zram, layout btrfs. L2 tutto verde
- [x] `bin/`: `agentctl`, `aitools`, `doctor`
- [x] `ux/`: `/etc/skel`, TUI di benvenuto, prompt con branch git, xdg-user-dirs
- [ ] Harness L3 in QEMU — **bloccato**, serve una macchina con KVM (E2)
- [ ] Primo giudizio L4 e primo report L5

Stato dei gate: **16 check, 15 verdi.** L'unico rosso e' L1.2 e resta rosso di
proposito: la correzione richiede una decisione che non appartiene al codice.

## Licenze

- **Codice e script**: GPL-3.0-or-later
- **Branding, grafica, documentazione**: CC-BY-SA-4.0

Il testo completo e' in [`LICENSES/`](LICENSES/). Il repo segue
[REUSE](https://reuse.software/): ogni file porta il proprio header SPDX, e il
gate L2.4 lo verifica.
