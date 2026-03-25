import { query } from "@anthropic-ai/claude-agent-sdk";

export interface ProfileData {
  url: string;
  rawContent: string;
  fetchedAt: string;
}

const FETCH_PROMPT = (profileUrl: string) =>
  `Visita e analizza il profilo LinkedIn: ${profileUrl}

Estrai TUTTE le seguenti informazioni in modo strutturato:

1. **Nome completo e titolo corrente**
2. **Headline** (il sottotitolo sotto il nome)
3. **Location**
4. **About/Summary** (testo completo)
5. **Esperienza lavorativa** (tutti i ruoli: azienda, titolo, periodo, descrizione)
6. **Formazione** (tutti i titoli di studio)
7. **Skills** (lista completa)
8. **Certificazioni** (se presenti)
9. **Lingue** (se presenti)
10. **Recommendations** (numero e qualche estratto)
11. **Attività recente** (ultimi post o articoli pubblicati, se visibili)
12. **Connessioni** (numero approssimativo se visibile)
13. **Follower** (se visibile)

Formatta l'output come JSON strutturato con tutti i campi trovati.
Se alcune sezioni non sono visibili o non accessibili, indicalo esplicitamente.

IMPORTANTE: Recupera il contenuto più dettagliato possibile. Questo è per un'analisi professionale di personal branding.`;

export async function fetchLinkedInProfile(
  profileUrl: string,
): Promise<ProfileData> {
  console.log(`\n🔍 Recupero profilo LinkedIn: ${profileUrl}\n`);

  let rawContent = "";

  for await (const message of query({
    prompt: FETCH_PROMPT(profileUrl),
    options: {
      allowedTools: ["WebFetch", "WebSearch"],
      maxTurns: 5,
    },
  })) {
    if ("result" in message) {
      rawContent = message.result;
    }
  }

  if (!rawContent) {
    throw new Error("Impossibile recuperare il profilo LinkedIn.");
  }

  return {
    url: profileUrl,
    rawContent,
    fetchedAt: new Date().toISOString(),
  };
}

export async function searchLinkedInProfile(
  profileUrl: string,
  fullName: string,
): Promise<ProfileData> {
  console.log(`\n🔎 Ricerca pubblica per: ${fullName}\n`);

  let rawContent = "";

  const searchPrompt = `Cerca informazioni professionali pubbliche su ${fullName} LinkedIn: ${profileUrl}

Usa WebSearch per trovare:
1. Informazioni sul profilo LinkedIn pubblico
2. Articoli scritti o condivisi
3. Menzioni in media o pubblicazioni
4. Progetti o portfolio pubblici
5. Presentazioni o talk pubblici

Poi visita il profilo LinkedIn con WebFetch per estrarre tutto il contenuto visibile pubblicamente.

Struttura tutto il contenuto trovato in modo dettagliato.`;

  for await (const message of query({
    prompt: searchPrompt,
    options: {
      allowedTools: ["WebFetch", "WebSearch"],
      maxTurns: 8,
    },
  })) {
    if ("result" in message) {
      rawContent = message.result;
    }
  }

  if (!rawContent) {
    throw new Error("Nessuna informazione trovata per il profilo.");
  }

  return {
    url: profileUrl,
    rawContent,
    fetchedAt: new Date().toISOString(),
  };
}
