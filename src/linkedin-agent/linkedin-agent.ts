#!/usr/bin/env bun

/**
 * LinkedIn Profile AI Agent
 *
 * Monitora e migliora il tuo profilo LinkedIn con analisi AI assertiva.
 * Usa Claude Opus 4.6 con adaptive thinking per analisi profonde.
 *
 * Usage:
 *   bun run src/linkedin-agent/linkedin-agent.ts [command] [options]
 *
 * Commands:
 *   analyze   - Analisi completa del profilo (default)
 *   monitor   - Confronta con l'ultima analisi e mostra i progressi
 *   strategy  - Genera solo la strategia contenuti
 *
 * Options:
 *   --url     URL del profilo LinkedIn (default: simonecapuzzoni)
 *   --name    Nome del professionista per la ricerca
 */

import {
  fetchLinkedInProfile,
  searchLinkedInProfile,
} from "./fetcher.js";
import { analyzeProfile, monitorProfile } from "./analyzer.js";
import {
  saveAnalysis,
  saveMonitoring,
  loadLastAnalysis,
  printSummary,
} from "./reporter.js";

const DEFAULT_PROFILE_URL = "https://www.linkedin.com/in/simonecapuzzoni/";
const DEFAULT_NAME = "Simone Capuzzoni";

function parseArgs() {
  const args = process.argv.slice(2);
  const command = args[0] ?? "analyze";

  const urlIdx = args.indexOf("--url");
  const nameIdx = args.indexOf("--name");

  return {
    command,
    url: urlIdx >= 0 ? (args[urlIdx + 1] ?? DEFAULT_PROFILE_URL) : DEFAULT_PROFILE_URL,
    name: nameIdx >= 0 ? (args[nameIdx + 1] ?? DEFAULT_NAME) : DEFAULT_NAME,
  };
}

function printBanner() {
  console.log(`
╔════════════════════════════════════════════════════════════╗
║         🤖 LinkedIn Profile AI Agent                       ║
║         Powered by Claude Opus 4.6 + Adaptive Thinking     ║
╚════════════════════════════════════════════════════════════╝
`);
}

async function runAnalysis(url: string, name: string) {
  console.log(`\n🎯 Target: ${name}`);
  console.log(`🔗 URL: ${url}\n`);

  let profileData;

  try {
    profileData = await fetchLinkedInProfile(url);
  } catch (err) {
    console.log(
      "⚠️  Fetch diretto non riuscito, avvio ricerca alternativa...\n",
    );
    profileData = await searchLinkedInProfile(url, name);
  }

  console.log(
    `\n✅ Dati profilo recuperati (${profileData.rawContent.length} caratteri)\n`,
  );

  const analysis = await analyzeProfile(profileData);

  saveAnalysis(analysis);
  printSummary(analysis);

  return analysis;
}

async function runMonitoring(url: string, name: string) {
  const lastAnalysis = loadLastAnalysis(url);

  if (!lastAnalysis) {
    console.log(
      "\n⚠️  Nessuna analisi precedente trovata. Eseguo analisi completa...\n",
    );
    return runAnalysis(url, name);
  }

  const lastDate = new Date(lastAnalysis.analyzedAt).toLocaleString("it-IT");
  console.log(`\n📅 Ultima analisi: ${lastDate}`);
  console.log(`📊 Score precedente: ${lastAnalysis.scores.overall}/10\n`);

  let profileData;
  try {
    profileData = await fetchLinkedInProfile(url);
  } catch {
    profileData = await searchLinkedInProfile(url, name);
  }

  const monitoring = await monitorProfile(profileData, lastAnalysis);

  saveMonitoring(url, monitoring);

  console.log(`\n${"═".repeat(60)}`);
  console.log(`📈 SCORE DI PROGRESSO: ${monitoring.progressScore}/100`);

  if (monitoring.improvements.length > 0) {
    console.log(`\n✅ Miglioramenti implementati (${monitoring.improvements.length}):`);
    monitoring.improvements.slice(0, 3).forEach((i) => console.log(`   • ${i}`));
  }

  if (monitoring.pendingActions.length > 0) {
    console.log(`\n⏳ Azioni ancora pendenti (${monitoring.pendingActions.length}):`);
    monitoring.pendingActions.slice(0, 3).forEach((a) => console.log(`   • ${a}`));
  }
  console.log("═".repeat(60));

  return monitoring;
}

async function main() {
  printBanner();

  const { command, url, name } = parseArgs();

  if (!process.env["ANTHROPIC_API_KEY"]) {
    console.error("❌ ERRORE: Variabile ANTHROPIC_API_KEY non impostata.");
    console.error(
      "   Imposta la chiave API: export ANTHROPIC_API_KEY=your_key_here",
    );
    process.exit(1);
  }

  console.log(`⚡ Comando: ${command.toUpperCase()}`);

  try {
    switch (command) {
      case "analyze":
        await runAnalysis(url, name);
        break;

      case "monitor":
        await runMonitoring(url, name);
        break;

      default:
        console.error(`❌ Comando non riconosciuto: ${command}`);
        console.error("   Comandi disponibili: analyze, monitor");
        process.exit(1);
    }

    console.log("\n✨ Agente completato con successo!\n");
  } catch (error) {
    console.error(
      "\n❌ Errore durante l'esecuzione:",
      error instanceof Error ? error.message : error,
    );
    process.exit(1);
  }
}

if (import.meta.main) {
  await main();
}
