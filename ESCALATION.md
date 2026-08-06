<!--
SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# ESCALATION — iterazioni 0 e 1

> **Aggiornamento iterazione 1.** E1 e' stato **risolto per decisione umana**:
> Debian senza bootc. Il disco avviabile lo costruisce `image/mkdisk.sh`, e il
> sistema **si avvia davvero**. Le tre decisioni che accompagnavano E1 — sway
> per ora, wrapper degli agenti con indicazione visibile, qcow2 per macchina con
> KVM — sono implementate.
>
> Cosa ha insegnato il primo avvio vero, in una riga: **quattro difetti che
> nessun gate L1 o L2 poteva vedere.** Sono elencati nei punti da 14 a 17 e sono
> la giustificazione migliore che il gate L3 possa avere. Il piu' grave, il
> punto 14, faceva sparire l'intera home dell'utente a runtime mentre nel
> l'immagine i file c'erano tutti.

---

# Storico: iterazione 0

Due ostacoli non risolvibili dentro il ciclo autonomo. In entrambi i casi la
soglia **non e' stata toccata**: il gate corrispondente resta rosso e la
decisione passa al gate L5.

---

## E1 — bootc non e' installabile su Debian 13 Trixie

**Gate bloccato:** L1.2 (`bootc container lint` exit 0)
**Conseguenza:** il gate L1 non puo' chiudere. 6 check su 7 passano.

### Cosa e' stato verificato

| Verifica | Esito |
|---|---|
| `bootc` in Debian trixie | non disponibile |
| `bootc` in qualsiasi suite Debian (API sources.debian.org) | `"exact": null` — non esiste |
| Binari precompilati nelle release upstream | nessun asset pubblicato |
| Build da sorgente con `cargo` di Debian (1.85.0) | **fallita** |
| Build da sorgente con toolchain rustup stable | **fallita** |

### Perche' le due build sono fallite

Il primo tentativo si e' fermato sul compilatore: `bootc` dichiara
`rust-version = "1.85.0"`, che Debian trixie soddisfa esattamente, ma le sue
dipendenze transitive chiedono di piu' — `openssh-keys` 0.6.5 vuole rustc
1.90.0, l'insieme `composefs-*` 0.7.0 vuole 1.88.0, `zlink` 1.88.

Il secondo tentativo ha rimosso quel vincolo installando un toolchain rustup
stable, e ha colpito il muro vero:

    Package dependency requirement 'ostree-1 >= 2025.3' could not be satisfied.
    Package 'ostree-1' has version '2025.2', required version is '>= 2025.3'

Questo secondo ostacolo **non e' aggirabile con un compilatore piu' recente**,
perche' non e' il compilatore a essere vecchio: e' la libreria di sistema.
Debian trixie ha `ostree` 2025.2, `bootc` ne pretende almeno 2025.3.

### Perche' non ho aggirato il gate

Disattivare L1.2, o farlo passare quando `bootc` e' assente, avrebbe reso
verde un gate che misura la proprieta' centrale del progetto: che l'artefatto
sia un'immagine bootc. Il check resta com'e' e fallisce con
`bootc non presente nell'immagine: senza bootc l'immagine non e' bootc`.

Va detto chiaramente perche' e' piu' che un dettaglio di packaging:
**l'obiettivo dichiarato del progetto e' "un'immagine bootc Debian 13", e la
combinazione bootc + Debian 13 non e' oggi realizzabile senza uscire da
Debian stable.**

### Opzioni, in ordine di costo crescente

1. **Compilare anche ostree 2025.3+ da sorgente**, in uno stadio di build
   separato, e installarlo nell'immagine accanto a bootc. Sostituisce una
   libreria di sistema con una versione fuori archivio: si perde la cadenza di
   patch di sicurezza Debian su `ostree`, che e' lo stesso motivo per cui R1
   vieta di ricompilare il kernel. Coerente con la lettera di R1, contrario al
   suo spirito.

2. **Prendere `ostree` da Debian forky/sid** e restare su trixie per il resto.
   Mescolare archivi: e' precisamente la classe di problema che R5 vieta per
   kali e parrot. Non lo raccomando.

3. **Cambiare base a CentOS Stream bootc o Fedora bootc**, dove bootc e'
   di prima classe e mantenuto a monte. Costo: R4 e il branding vanno
   riscritti, `profiles/*.yaml` passano da apt a dnf, e il progetto smette di
   essere "basato su Debian" — cioe' cambia una delle premesse.

4. **Rimandare bootc e spedire un'immagine OCI avviabile con altro**
   (`systemd-boot` + un installatore che scrive i sottovolumi btrfs di
   `system/btrfs/subvolumes.conf`). Si tiene Debian, si perdono rollback
   dell'OS e aggiornamenti transazionali — cioe' due delle cose per cui bootc
   era stato scelto. `agentctl` continuerebbe a funzionare, perche' opera sui
   progetti e non sull'OS.

5. **Aspettare** che ostree ≥ 2025.3 entri in Debian e tenere L1.2 rosso nel
   frattempo, con il resto del lavoro che procede.

**La mia raccomandazione: opzione 3 se "immagine bootc" e' il requisito
vincolante, opzione 4 se "basato su Debian" lo e'.** Sono in conflitto diretto
e la scelta e' di chi possiede il progetto, non mia. Le opzioni 1 e 2 vendono
sicurezza in cambio di comodita' e le sconsiglio entrambe.

---

## E2 — nessun KVM in questo ambiente: il gate L3 non e' misurabile

**Gate bloccato:** L3 nel suo insieme, in particolare L3.1, L3.2, L3.5, L3.6
**Conseguenza:** il ciclo autonomo si chiude a L2, non a L3.

### Cosa e' stato verificato

    ls -l /dev/kvm                  -> No such file or directory
    grep -E 'vmx|svm' /proc/cpuinfo -> nessun flag
    uname -r                        -> 6.18.5-fc-v18   (microVM Firecracker)
    systemd-detect-virt             -> docker

La macchina e' essa stessa una VM Firecracker che non espone la
virtualizzazione annidata. Non e' una configurazione da correggere: e' una
proprieta' dell'ambiente.

### Perche' questo invalida le misure, non solo le rallenta

`docker/Dockerfile.build` lo dice gia' nei suoi commenti: senza `--device
/dev/kvm` il boot in QEMU e' emulato. Un boot emulato non e' un boot lento in
modo proporzionale — e' lento in modo **non proporzionale**, perche' l'overhead
di emulazione colpisce l'I/O e le istruzioni privilegiate molto piu' del
calcolo. Quindi:

- **L3.1** (boot ≤ 25 s) misurerebbe la velocita' dell'emulatore, non del
  sistema
- **L3.5** (latenza di input < 100 ms con 40 processi in busy loop) e' la
  misura piu' importante del progetto e la piu' distrutta dall'emulazione: la
  contesa CPU emulata non ha alcun rapporto con quella reale
- **L3.6** (snapshot e rollback ≤ 10 s) misurerebbe l'I/O emulato
- **L3.2** (RAM ≤ 450 MB a riposo) e' l'unica forse ancora significativa,
  perche' l'occupazione di memoria dipende meno dall'emulazione

### Cosa NON ho fatto

Non ho alzato le soglie per renderle raggiungibili in emulazione, e non ho
convertito L3 in un check che gira senza KVM. Una soglia di 25 s alzata a 300 s
"perche' siamo in emulazione" non e' una soglia piu' permissiva: e' una misura
diversa che ha smesso di significare qualcosa.

### Cosa ho fatto

Il job `groundtruth` in `.github/workflows/build.yml` e' scritto, marcato
`if: false`, e comincia con una verifica esplicita che `/dev/kvm` esista, in
modo che non possa mai produrre un verde falso su un runner senza KVM. I
runner ospitati da GitHub non espongono `/dev/kvm`.

### Opzione proposta

Eseguire L3 su un runner self-hosted con virtualizzazione annidata, o su una
macchina fisica. Le soglie restano quelle scritte nel prompt: **25 s, 450 MB,
100 ms, 10 s.** Non propongo di cambiarle, perche' non ho dati validi con cui
argomentare un valore diverso — ed e' precisamente questa mancanza di dati che
rende improprio toccarle.

---

## Stato dei gate a fine iterazione 0

| Gate | Esito | Nota |
|---|---|---|
| L1.1 build | verde | |
| L1.2 bootc lint | **rosso** | E1, ostacolo strutturale |
| L1.3 shellcheck | verde | |
| L1.4 schema profili | verde | |
| L1.5 apt --simulate | verde | |
| L1.6 golden agentctl | verde | |
| L1.7 systemd verify | verde | |
| L2.1 dimensione | verde | |
| L2.2 denylist | verde | |
| L2.3 gitleaks | verde | falsificabilita' verificata |
| L2.4 reuse lint | verde | |
| L2.5 bin --help | verde | |
| L2.6 pacchetti dichiarati | verde | formalizzazione da rivedere, vedi sotto |
| L2.7 chiavi API | verde | falsificabilita' verificata |
| L2.8 NOTICE | verde | falsificabilita' verificata |
| L3 | **non eseguito** | E2, ambiente senza KVM |
| L4 | non eseguito | subordinato a L3 verde |

## Decisioni prese in autonomia che meritano revisione a L5

1. **Formalizzazione di L2.6.** Il confronto e' fra `apt-mark showmanual` e i
   `packages[]` dei profili, non fra `dpkg-query -W` completo e i profili.
   Pretendere che ogni dipendenza transitiva sia elencata a mano produrrebbe
   un manifest impossibile da mantenere, cioe' in pratica un gate spento. Il
   buco residuo — un pacchetto indesiderato che entra come dipendenza di uno
   dichiarato — e' coperto da L2.2, che guarda l'elenco completo. La
   motivazione e' nei commenti del check.

2. **Il Containerfile legge i pacchetti da `profiles/dev.yaml`** con uno stadio
   `manifest` separato, invece di elencarli a mano. Rende impossibile per
   costruzione la divergenza che L2.6 misura. Aggiunge uno stadio di build.

3. **`docker/extra-ca/`.** Aggiunto per far funzionare la build dietro un
   proxy che ri-termina il TLS: senza, `pip` e `curl` fallivano con
   `self-signed certificate in certificate chain`. La cartella puo' restare
   vuota e in quel caso il blocco e' un no-op. I `.crt` non sono versionati.

4. **Tre correzioni a `docker/Dockerfile.build`** rispetto al file originale:
   `yq` invece di `python3-yq` (il secondo non esiste in trixie); verifica
   `sha256` del tarball gitleaks, che i commenti del file stesso chiedevano ma
   che il `RUN` non faceva; `registries.conf`, `default_ulimits` e `nftables`
   per far funzionare podman annidato, che senza queste tre cose non
   costruisce niente.

5. **`DOCUMENTS=work` in `user-dirs.defaults`.** E' il modo piu' diretto per
   ottenere L3.11 (file manager aperto su `~/work`), ma dirotta una cartella
   XDG standard. Un utente che si aspetta `~/Documents` trovera' `~/work`.
   Alternativa piu' pulita e piu' fragile: una voce di segnalibro nel file
   manager.

6. **I tre profili non condividono un file base.** `dev` e `light` ripetono
   molti pacchetti. Un `base.yaml` con inclusione ridurrebbe la duplicazione,
   ma lo schema dei profili non prevede l'inclusione e aggiungerla era fuori
   dall'ordine di costruzione di questa iterazione.

7. **`sway` invece di `niri` come compositor.** Questa e' la decisione piu'
   visibile all'utente fra quelle che ho preso da solo. `niri` non e'
   pacchettizzato in Debian trixie, in nessuna sezione. Le VARIABILI DI
   PROGETTO indicano `sway` come alternativa prevista, e sway c'e' (1.10.1-2),
   quindi ho usato quella invece di compilare niri da sorgente e mantenerlo a
   mano dentro l'immagine — che avrebbe contraddetto lo spirito di R1, dove il
   software di base viene da Debian con la sua cadenza di patch.

   Da sapere per decidere: niri e' un compositor a tiling scrollabile, sway e'
   un clone di i3. Il modello di interazione e' diverso, non equivalente.
   Se `niri` e' un requisito e non una preferenza, le strade sono compilarlo
   nell'immagine o aspettare che entri in Debian. La sostituzione inversa e'
   un cambio di una riga in `profiles/dev.yaml` e una in `profiles/light.yaml`.

8. **`policykit-1` sostituito con `polkitd` + `pkexec`.** Il primo e' un
   pacchetto di transizione rimosso in trixie. Nessuna scelta da fare, ma
   registrato perche' e' una differenza rispetto a quanto scritto altrove.

9. **Correzione a L2.6, trovata mentre il gate girava.** La prima versione
   confrontava gli installati con l'unione di TUTTI i profili, e accusava
   l'immagine di non contenere `nmap`, `tcpdump` e `wireshark-common` — che
   stanno in `sec.yaml` e in un'immagine costruita da `dev.yaml` non devono
   esserci. Era il gate a misurare male, non l'immagine a essere sbagliata.
   Ora il confronto e' contro il profilo con `default: true`, sovrascrivibile
   con `UTOPIA_PROFILE`.

   Questa correzione **non** e' un'infrazione alla regola anti-gaming: non ho
   allentato una soglia per far passare l'immagine, ho corretto un check che
   misurava una proprieta' diversa da quella che dichiarava. La distinzione
   sta nella direzione dell'errore — il gate segnalava un problema che non
   esisteva, non taceva su uno che esisteva.

10. **Bug in `agentctl`, trovato eseguendolo e non leggendolo.** `is_subvolume`
    chiamava `need btrfs`, che fa `die`. Su qualsiasi macchina senza
    `btrfs-progs`, `agentctl new` creava il progetto — cartella, repo git,
    `AGENTS.md`, hook — e poi usciva con **127 senza stampare nulla**.
    L'utente vedeva un comando muto e un codice d'errore, con il lavoro in
    realta' fatto.

    Nessun gate lo aveva preso, e vale la pena capire perche': L2.5 verifica
    `--help`, L1.6 confronta `--help` col golden, L1.3 e' analisi statica.
    Nessuno dei quindici check esegue un sottocomando reale. E' un buco del
    metro, non un caso sfortunato: **L1 e L2 non possono vedere questa classe
    di errori, e L3.9 (`agentctl new demo` in <= 5 s) e' il primo check che li
    vedrebbe** — ma L3 richiede KVM (E2). Da tenere presente quando si decide
    quanta fiducia dare a un L1+L2 verde.

    Una funzione che risponde a una domanda non deve morire. Corretta per
    restituire 1, e ora `agentctl new` stampa cosa ha creato e avverte che
    senza btrfs gli snapshot non ci sono.

11. **`reuse` salta i file ignorati da git, quindi `docker/extra-ca/**.crt`
    non va annotato.** Registrato perche' ci sono arrivato per la strada
    sbagliata. Un `LicenseRef` dedicato con il suo testo in `LICENSES/`
    sembrava la scelta pulita, ma passava il lint solo quando i certificati
    erano presenti sul disco: su un checkout pulito quel file di licenza
    diventava "unused", e `reuse lint` falisce sulle licenze non usate. Il
    gate avrebbe dato esiti diversi sulla stessa revisione a seconda della
    configurazione di rete locale. Verificato ora in entrambi gli stati, con
    6 certificati e con zero.

12. **Aggiunto L1.8, che il prompt non prevede.** Il prompt enumera L1.1..L1.7
    e io ne ho aggiunto un ottavo: esecuzione reale dei sottocomandi di `bin/`.
    E' una deviazione dall'elenco e va approvata o rifiutata, ma la
    motivazione e' il punto 10 qui sopra — quell'elenco non poteva vedere un
    `agentctl new` che esce 127 muto.

    Aggiungere un check non e' truccare un gate: non rende piu' facile
    passare, rende piu' difficile. 28 asserzioni, fra cui che l'hook
    pre-commit blocchi davvero una chiave e lasci passare un commit
    legittimo, e che `aitools doctor` non stampi mai il valore di una chiave.

    **Il primo tentativo era inutile e vale la pena sapere perche'.**
    Eseguiva `agentctl` col PATH normale, e passava anche col bug
    reintrodotto: l'ambiente di build contiene `btrfs-progs`, quindi
    `need btrfs` non moriva e il ramo degradato non veniva mai percorso. Un
    check che dipende da cosa e' installato non misura la proprieta' che
    dichiara. Ora costruisce un PATH ridotto senza btrfs, verifica prima di
    tutto che in quel PATH `btrfs` sia davvero irraggiungibile, e l'ho
    validato in entrambe le direzioni: verde sul codice corretto, rosso con il
    difetto rimesso al suo posto.

13. **Lo storage di podman va su volume.** L'immagine costruita da L1.1 e' il
    soggetto di L2.1, L2.2 e L2.6. Con `docker run --rm` senza volume su
    `/var/lib/containers`, quell'immagine svanisce insieme al container e i
    tre check falliscono con `immagine assente` — un messaggio che sembra
    accusare la build e invece accusa l'invocazione. README e workflow ora
    montano `utopia-containers` e ne spiegano il perche'. Merita revisione
    perche' introduce uno stato condiviso fra esecuzioni dei gate: un volume
    stantio puo' far passare un check su un'immagine vecchia. Su CI il volume
    nasce pulito a ogni run, in locale no.

---

## Difetti trovati SOLO dal primo avvio vero (iterazione 1)

Questi quattro punti sono la ragione per cui il gate L3 esiste. Nessuno di essi
era osservabile da L1 o L2, che ispezionano l'immagine OCI: in tutti e quattro i
casi l'immagine era corretta e il sistema avviato non lo era.

14. **I sottovolumi vuoti nascondevano l'immagine. Il difetto piu' grave.**

    `mkdisk.sh` metteva tutto il rootfs in `@` e creava `@home`, `@var`, `@log`
    e `@containers` vuoti. Ma `fstab` monta `@home` su `/home`: un `@home`
    **vuoto** montato sopra `/home` nasconde la home costruita dentro `@`. Al
    primo avvio l'autodiagnosi diceva

        work/: ASSENTE     config sway: ASSENTE     config waybar: ASSENTE

    mentre nell'immagine quei file c'erano tutti, verificati. Lo stesso valeva
    per `@var` e `@log`, che coprivano l'intero `/var`.

    Conseguenza pratica: l'utente si trovava una home vuota, senza
    `.bash_profile`, quindi **sway non partiva** e il sistema si fermava a una
    console. Il sintomo — "la grafica non parte" — non somigliava per niente
    alla causa.

    Corretto distribuendo il rootfs nei sottovolumi che lo monteranno, con
    l'ordine dei livelli piu' profondi prima (`@log` prima di `@var`, altrimenti
    `@var` si porta via anche `/var/log`).

15. **`/etc/hostname` non si puo' scrivere in un `RUN`.** podman e buildah lo
    bind-montano durante ogni `RUN`, quindi `echo utopia > /etc/hostname`
    scriveva nel mount temporaneo e il layer conservava il valore della base. Il
    primo avvio salutava con `debuerreotype login:` — il nome dello strumento
    con cui Debian costruisce le sue immagini base. Ora lo scrive `mkdisk.sh`
    sul rootfs estratto, dove nessun bind mount interferisce. `os-release` e
    `issue` invece persistono, perche' non sono file che il motore OCI gestisce.

16. **`doctor` moriva alla riga 16 con `HOME: unbound variable`.** Eseguito da
    un servizio systemd l'ambiente non ha `HOME`, e con `set -u` la diagnostica
    terminava prima di diagnosticare qualsiasi cosa. Il gate L1.8 la eseguiva
    sempre da una shell interattiva, dove `HOME` c'e' sempre.

17. **`TimeoutStartSec=45` troncava l'autodiagnosi.** In emulazione senza KVM
    ogni comando e' lentissimo: il servizio veniva ucciso a metà elenco. Alzato
    a 300 s.

    Nella stessa area, due difetti miei di scrittura che valgono come nota
    metodologica: l'output era interamente **duplicato** perche' lo script
    faceva `tee /dev/console` mentre l'unita' aveva gia'
    `StandardOutput=journal+console`; e un apostrofo dentro `${var:-...}`
    produceva un **errore di sintassi bash** che ha fatto fallire il servizio.
    Il secondo e' il terzo errore della stessa famiglia in questo progetto
    (apostrofi in stringhe di shell) e **shellcheck lo avrebbe preso**: era il
    gate L1.3 a non essere stato eseguito prima di avviare la VM. La lezione non
    e' sugli apostrofi, e' sull'ordine: i gate prima della VM, sempre.

## Cosa resta aperto

- **Le misure di L3 non sono ancora valide** (E2). Il boot in emulazione
  dimostra che il sistema funziona, non quanto e' veloce. `utopia.emulated=1`
  marca esplicitamente questi avvii perche' nessuno confronti quei tempi con le
  soglie di L3.1 e L3.2.
- **`sway` non e' ancora stato visto in esecuzione.** L'avvio headless non ha
  DRM; la config c'e' e `.bash_profile` la avvia su tty1 con
  `WLR_RENDERER=pixman`, ma finche' non gira su una macchina con display la
  sessione grafica resta verificata solo strutturalmente.
- **La password e' `utopia` e scade al primo login.** Va bene per un'immagine di
  prova in QEMU, **non** per un'immagine distribuita. Prima di qualsiasi
  pubblicazione va sostituita da una creazione utente al primo avvio.
- **`profiles/sec.yaml`** e' scritto ma i container distrobox non sono provati.
- **niri**, rinviato per decisione: sway ora, niri quando il resto e' verde.
