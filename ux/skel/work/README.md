<!--
SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# I tuoi progetti stanno qui

Un progetto per cartella: `~/work/<nome>`. Niente di piu' profondo, niente
nascosto altrove.

    agentctl new mio-progetto     crea la cartella, il repo git e AGENTS.md
    cd ~/work/mio-progetto

## Prima di lanciare un agente

    agentctl snapshot .           fotografia del progetto, adesso

## Dopo

    agentctl diff .               cosa ha cambiato
    agentctl rollback .           annulla tutto, torna allo snapshot

Il rollback riguarda **questa cartella**, non il sistema operativo. Per l'OS
si usa `bootc rollback`: sono due cose distinte.

## Se qualcosa non torna

    doctor                        controlla il sistema
    aitools doctor                controlla i CLI AI

Gli agenti girano in `agents.slice`, con CPU e memoria limitate: un loop
impazzito rallenta se stesso, non il tuo desktop.
