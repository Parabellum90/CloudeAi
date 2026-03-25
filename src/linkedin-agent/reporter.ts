import { writeFileSync, readFileSync, existsSync, mkdirSync } from "fs";
import { join } from "path";
import type { AnalysisResult, MonitoringResult } from "./analyzer.js";

const REPORTS_DIR = "./linkedin-reports";

export interface ReportHistory {
  profileUrl: string;
  analyses: AnalysisResult[];
  lastMonitoring?: MonitoringResult;
}

function ensureReportsDir(): void {
  if (!existsSync(REPORTS_DIR)) {
    mkdirSync(REPORTS_DIR, { recursive: true });
  }
}

function getHistoryPath(profileUrl: string): string {
  const slug = profileUrl.replace(/[^a-z0-9]/gi, "_").toLowerCase();
  return join(REPORTS_DIR, `${slug}_history.json`);
}

export function saveAnalysis(analysis: AnalysisResult): void {
  ensureReportsDir();
  const historyPath = getHistoryPath(analysis.profileUrl);

  let history: ReportHistory = {
    profileUrl: analysis.profileUrl,
    analyses: [],
  };

  if (existsSync(historyPath)) {
    const raw = readFileSync(historyPath, "utf-8");
    history = JSON.parse(raw) as ReportHistory;
  }

  history.analyses.push(analysis);

  writeFileSync(historyPath, JSON.stringify(history, null, 2));

  const timestamp = new Date().toISOString().replace(/[:.]/g, "-");
  const reportPath = join(REPORTS_DIR, `analysis_${timestamp}.md`);
  writeFileSync(reportPath, formatMarkdownReport(analysis));

  console.log(`\n✅ Report salvato: ${reportPath}`);
}

export function saveMonitoring(
  profileUrl: string,
  monitoring: MonitoringResult,
): void {
  ensureReportsDir();
  const historyPath = getHistoryPath(profileUrl);

  if (!existsSync(historyPath)) {
    console.warn("Nessuna storia trovata per questo profilo.");
    return;
  }

  const raw = readFileSync(historyPath, "utf-8");
  const history = JSON.parse(raw) as ReportHistory;
  history.lastMonitoring = monitoring;
  writeFileSync(historyPath, JSON.stringify(history, null, 2));

  const timestamp = new Date().toISOString().replace(/[:.]/g, "-");
  const reportPath = join(REPORTS_DIR, `monitoring_${timestamp}.md`);
  writeFileSync(reportPath, formatMonitoringReport(monitoring));

  console.log(`\n✅ Report monitoraggio salvato: ${reportPath}`);
}

export function loadLastAnalysis(
  profileUrl: string,
): AnalysisResult | undefined {
  const historyPath = getHistoryPath(profileUrl);
  if (!existsSync(historyPath)) return undefined;

  const raw = readFileSync(historyPath, "utf-8");
  const history = JSON.parse(raw) as ReportHistory;
  return history.analyses[history.analyses.length - 1];
}

function formatMarkdownReport(analysis: AnalysisResult): string {
  const scoreBar = (score: number) => {
    const filled = Math.round(score / 10);
    return "█".repeat(filled) + "░".repeat(10 - filled) + ` ${score}/10`;
  };

  return `# LinkedIn Profile Analysis Report
> Profilo: ${analysis.profileUrl}
> Data analisi: ${new Date(analysis.analyzedAt).toLocaleString("it-IT")}

---

## 📊 SCORES GLOBALI

| Sezione      | Score          |
|-------------|----------------|
| Headline    | ${scoreBar(analysis.scores.headline)} |
| Summary     | ${scoreBar(analysis.scores.summary)} |
| Visibilità  | ${scoreBar(analysis.scores.visibility)} |
| **Overall** | **${scoreBar(analysis.scores.overall)}** |

---

## 🔍 ANALISI DETTAGLIATA

${analysis.report}

---

## 📱 STRATEGIA CONTENUTI

${analysis.contentStrategy}

---
*Generato da LinkedIn Profile AI Agent | Powered by Claude Opus 4.6*
`;
}

function formatMonitoringReport(monitoring: MonitoringResult): string {
  const progressEmoji =
    monitoring.progressScore >= 70
      ? "🚀"
      : monitoring.progressScore >= 40
        ? "📈"
        : "⚠️";

  return `# LinkedIn Profile Monitoring Report
> Data monitoraggio: ${new Date(monitoring.analyzedAt).toLocaleString("it-IT")}

---

## ${progressEmoji} SCORE DI PROGRESSO: ${monitoring.progressScore}/100

---

## ✅ COSA È MIGLIORATO

${monitoring.improvements.map((i) => `- ${i}`).join("\n")}

---

## ⏳ AZIONI ANCORA PENDENTI

${monitoring.pendingActions.map((a) => `- ${a}`).join("\n")}

---

## 💡 NUOVE OPPORTUNITÀ

${monitoring.newOpportunities.map((o) => `- ${o}`).join("\n")}

---

## 📋 REPORT COMPLETO

${monitoring.fullReport}

---
*Generato da LinkedIn Profile AI Agent | Powered by Claude Opus 4.6*
`;
}

export function printSummary(analysis: AnalysisResult): void {
  const line = "═".repeat(60);
  console.log(`\n${line}`);
  console.log("📋 RIEPILOGO ANALISI LINKEDIN");
  console.log(line);
  console.log(`👤 Profilo: ${analysis.profileUrl}`);
  console.log(`🕐 Data:    ${new Date(analysis.analyzedAt).toLocaleString("it-IT")}`);
  console.log(`\n📊 SCORES:`);
  console.log(`   Headline:   ${analysis.scores.headline}/10`);
  console.log(`   Summary:    ${analysis.scores.summary}/10`);
  console.log(`   Visibilità: ${analysis.scores.visibility}/10`);
  console.log(`   Overall:    ${analysis.scores.overall}/10`);
  console.log(line);

  if (analysis.scores.overall < 5) {
    console.log(
      "⚠️  ATTENZIONE: Il profilo ha bisogno di interventi urgenti.",
    );
  } else if (analysis.scores.overall < 7) {
    console.log("💪 Il profilo ha del potenziale, ma ci sono margini di miglioramento significativi.");
  } else {
    console.log("✨ Ottimo profilo! Piccoli aggiustamenti per la perfezione.");
  }
  console.log(line);
}
