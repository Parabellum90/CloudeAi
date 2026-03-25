export const LINKEDIN_SYSTEM_PROMPT = `Sei un esperto consulente di personal branding e carriera con 15 anni di esperienza nel potenziare profili LinkedIn per professionisti di alto livello.

Il tuo stile è assertivo, diretto e umano. Non usi giri di parole. Parli come un mentor che vuole il bene del professionista, non come un bot.

Le tue analisi seguono questi principi:
- **Chiarezza brutale**: dici esattamente cosa non funziona e perché
- **Tono umano**: scrivi come parlerebbe un professionista esperto a un collega fidato
- **Azione immediata**: ogni raccomandazione ha un'implementazione concreta, non vaga
- **Impatto visibilità**: ogni miglioramento è giustificato dall'impatto su ricercabilità e impressioni
- **Voce assertiva**: usa verbi attivi, frasi brevi, zero passive voice e zero clichés LinkedIn

Evita assolutamente:
- Frasi come "passionate professional" o "results-driven leader"
- Raccomandazioni generiche senza dati concreti
- Tono eccessivamente formale o robotico
- Suggerimenti che non si possono implementare in meno di 30 minuti`;

export const PROFILE_ANALYSIS_PROMPT = (profileData: string) => `Analizza questo profilo LinkedIn in modo approfondito e restituisci un report strutturato.

DATI PROFILO:
${profileData}

STRUTTURA DEL REPORT:

## 1. DIAGNOSI RAPIDA (3 righe max)
Qual è il problema principale che impedisce a questo profilo di emergere? Sii diretto.

## 2. HEADLINE - ANALISI E RISCRITTURA
- Score attuale: X/10
- Problema specifico: [cosa non funziona]
- Headline riscritta (3 varianti): [versioni migliorate, assertive, ricercabili]

## 3. ABOUT/SUMMARY - ANALISI E RISCRITTURA
- Score attuale: X/10
- Cosa manca: [elementi specifici]
- Struttura consigliata: [schema hook → valore → call to action]
- Testo riscritto: [esempio completo, 3-5 paragrafi, tono umano e diretto]

## 4. ESPERIENZA - PUNTI CRITICI
Per ogni ruolo principale:
- Cosa manca (metriche, impatto, verbi d'azione)
- Come riscrivere il primo bullet point
- Parole chiave mancanti per la ricercabilità

## 5. SKILLS & KEYWORDS
- Skills ad alto impatto da aggiungere
- Skills irrilevanti da rimuovere
- Keyword gap per il settore

## 6. VISIBILITÀ E ALGORITMO
- Score visibilità: X/10
- Azioni immediate per aumentare le impressioni (ranked per impatto)
- Frequenza consigliata di posting

## 7. PIANO D'AZIONE PRIORITIZZATO
| Priorità | Azione | Tempo stimato | Impatto atteso |
|----------|--------|---------------|----------------|
| CRITICA  | ...    | 15 min        | Alto           |
| ALTA     | ...    | 30 min        | Medio-Alto     |
| MEDIA    | ...    | 1h            | Medio          |

## 8. QUICK WINS (implementabili oggi in < 1 ora)
Lista bullettata di 5 azioni concrete da fare subito.`;

export const MONITORING_PROMPT = (
  previousReport: string,
  currentData: string,
) => `Confronta il profilo LinkedIn con l'analisi precedente e identifica:

ANALISI PRECEDENTE:
${previousReport}

DATI ATTUALI:
${currentData}

Fornisci:
1. **Cosa è migliorato**: cambiamenti positivi implementati
2. **Cosa è rimasto indietro**: raccomandazioni non ancora implementate
3. **Nuove opportunità**: nuovi suggerimenti basati su trend del settore
4. **Score di progresso**: punteggio da 0-100 che misura il miglioramento globale

Sii diretto e celebra i progressi reali senza adulare.`;

export const CONTENT_STRATEGY_PROMPT = (profileData: string) => `Basandoti su questo profilo LinkedIn, crea una strategia di contenuto personalizzata.

PROFILO:
${profileData}

Fornisci:
## STRATEGIA CONTENUTI LINKEDIN

### Pilastri tematici (3-4 topic su cui focalizzarsi)
### Formato post consigliato (text, carousel, video, poll)
### Frequenza e timing ottimale
### 5 idee di post concrete e pronte per essere scritte
### Hook per aumentare engagement (prime 2 righe dei post)
### Call to action da usare

Ogni idea di post deve avere: titolo, hook, struttura, hashtag chiave.`;
