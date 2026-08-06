<!--
SPDX-FileCopyrightText: 2026 Alessandro Ruggiero
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# CA aggiuntive per l'ambiente di build

Questa cartella esiste per un caso preciso: reti dove l'uscita HTTPS passa da
un proxy che ri-termina il TLS. Proxy aziendali, sandbox CI, mirror interni.
In quelle reti `pip` e `curl` dentro l'immagine di build vedono un certificato
self-signed e la build si interrompe con
`CERTIFICATE_VERIFY_FAILED: self-signed certificate in certificate chain`.

## Uso

Copia qui i certificati della CA, uno per file, in formato PEM ed
**estensione `.crt`**:

    cp /percorso/della/mia-ca.crt docker/extra-ca/

Poi ricostruisci l'ambiente:

    docker build -t utopia-build -f docker/Dockerfile.build .

`update-ca-certificates` li aggiunge al trust store di sistema, e le variabili
`SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE` e `PIP_CERT` fanno in
modo che valgano anche per gli strumenti Python, che altrimenti userebbero il
bundle di `certifi` ignorando il sistema.

## Vincoli

- Un solo certificato per file. `update-ca-certificates` indicizza per hash e
  su un file multi-certificato legge solo il primo: un bundle da 150 CA
  concatenate viene silenziosamente troncato a una.
- Solo CA, mai chiavi private. I `.crt` sono esclusi dal versionamento in
  `.gitignore` perche' sono configurazione locale di rete, non codice del
  progetto: R6 vieta segreti nel repo, e una CA privata aziendale e'
  informazione che non appartiene a un repo pubblico.

## Se la cartella resta vuota

Non succede niente. Il `COPY` copia la sola documentazione,
`update-ca-certificates` non trova `.crt` da aggiungere, e la build procede
identica a una rete non intercettata. Non serve rimuovere il blocco.
