# Instagram Automation Setup

Questa automazione usa l'**Instagram Graph API ufficiale** — nessuna violazione dei Terms of Service.

## Prerequisiti

1. **Account Instagram Business o Creator** (non personal)
2. **Pagina Facebook** collegata all'account Instagram
3. **App Facebook** su [developers.facebook.com](https://developers.facebook.com)

## Step 1: Configura l'App Facebook

1. Vai su [developers.facebook.com](https://developers.facebook.com) → **My Apps** → **Create App**
2. Scegli tipo **Business**
3. Aggiungi il prodotto **Instagram Graph API**
4. In **Settings → Basic** annota `App ID` e `App Secret`

## Step 2: Ottieni il Token di Accesso

```bash
# 1. Genera un token utente temporaneo (dalla Graph API Explorer)
# Permessi necessari: instagram_basic, instagram_content_publish, pages_read_engagement

# 2. Converti in long-lived token (dura 60 giorni)
curl -X GET \
  "https://graph.facebook.com/v21.0/oauth/access_token?\
  grant_type=fb_exchange_token&\
  client_id=TUO_APP_ID&\
  client_secret=TUO_APP_SECRET&\
  fb_exchange_token=TOKEN_TEMPORANEO"

# 3. Ottieni l'Instagram Business Account ID
curl "https://graph.facebook.com/v21.0/me/accounts?access_token=TOKEN_LONG_LIVED"
# Poi con il page_id:
curl "https://graph.facebook.com/v21.0/PAGE_ID?fields=instagram_business_account&access_token=TOKEN"
```

## Step 3: Configura i GitHub Secrets

Nel tuo repository → **Settings** → **Secrets and variables** → **Actions**:

| Secret | Valore |
|--------|--------|
| `ANTHROPIC_API_KEY` | La tua chiave API Anthropic |
| `INSTAGRAM_ACCESS_TOKEN` | Token long-lived ottenuto sopra |
| `INSTAGRAM_BUSINESS_ACCOUNT_ID` | ID account Instagram Business |
| `FACEBOOK_APP_ID` | App ID (per refresh token) |
| `FACEBOOK_APP_SECRET` | App Secret (per refresh token) |
| `UNSPLASH_ACCESS_KEY` | (Opzionale) Per immagini automatiche da Unsplash |

## Step 4: Usa Immagini Proprie

Per usare le tue immagini invece di Unsplash:
- Attiva il workflow manualmente con `workflow_dispatch`
- Fornisci l'URL dell'immagine nel campo `image_url`

Oppure ospita le immagini su un CDN/S3 e modificare lo step `get_image`.

## Funzionamento

```
Ogni giorno alle 12:00 (ora italiana):
1. Claude genera caption + hashtag virali
2. Unsplash fornisce un'immagine tematica (opzionale)
3. Post pubblicato via Instagram Graph API
```

## Trigger Manuale

Puoi attivare il workflow manualmente da GitHub → **Actions** → **Instagram Content Automation** → **Run workflow**, specificando:
- `topic`: argomento del post (es. "motivazione", "business tips")
- `image_url`: URL dell'immagine da usare

## Rinnovo Token

Il token scade ogni **60 giorni**. Il workflow `Refresh Instagram Access Token` lo rinnova automaticamente ogni 50 giorni. Riceverai un log con il nuovo token da copiare nel Secret.

## Note sui Limiti API

- Max **50 post al giorno** per account
- Solo account **Business o Creator** possono usare la Content Publishing API
- Le immagini devono essere **accessibili pubblicamente** via URL (HTTPS)
