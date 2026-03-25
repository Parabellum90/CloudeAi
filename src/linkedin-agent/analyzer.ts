import Anthropic from "@anthropic-ai/sdk";
import {
  LINKEDIN_SYSTEM_PROMPT,
  PROFILE_ANALYSIS_PROMPT,
  MONITORING_PROMPT,
  CONTENT_STRATEGY_PROMPT,
} from "./prompts.js";
import type { ProfileData } from "./fetcher.js";

const client = new Anthropic();

export interface AnalysisResult {
  profileUrl: string;
  analyzedAt: string;
  report: string;
  contentStrategy: string;
  scores: {
    headline: number;
    summary: number;
    visibility: number;
    overall: number;
  };
}

export interface MonitoringResult {
  analyzedAt: string;
  progressScore: number;
  improvements: string[];
  pendingActions: string[];
  newOpportunities: string[];
  fullReport: string;
}

async function streamAnalysis(
  prompt: string,
  label: string,
): Promise<string> {
  process.stdout.write(`\n${label}\n`);

  const stream = client.messages.stream({
    model: "claude-opus-4-6",
    max_tokens: 8000,
    thinking: { type: "adaptive" },
    system: LINKEDIN_SYSTEM_PROMPT,
    messages: [{ role: "user", content: prompt }],
  });

  let fullText = "";

  for await (const event of stream) {
    if (
      event.type === "content_block_delta" &&
      event.delta.type === "text_delta"
    ) {
      process.stdout.write(event.delta.text);
      fullText += event.delta.text;
    }
  }

  process.stdout.write("\n");
  return fullText;
}

export async function analyzeProfile(
  profileData: ProfileData,
): Promise<AnalysisResult> {
  console.log("\n🧠 Avvio analisi approfondita del profilo...\n");
  console.log("═".repeat(60));

  const [report, contentStrategy] = await Promise.all([
    streamAnalysis(
      PROFILE_ANALYSIS_PROMPT(profileData.rawContent),
      "📊 REPORT DI ANALISI COMPLETA:",
    ),
    streamAnalysis(
      CONTENT_STRATEGY_PROMPT(profileData.rawContent),
      "📱 STRATEGIA CONTENUTI:",
    ),
  ]);

  const scores = extractScores(report);

  return {
    profileUrl: profileData.url,
    analyzedAt: new Date().toISOString(),
    report,
    contentStrategy,
    scores,
  };
}

export async function monitorProfile(
  profileData: ProfileData,
  previousAnalysis: AnalysisResult,
): Promise<MonitoringResult> {
  console.log("\n🔄 Avvio monitoraggio profilo...\n");
  console.log("═".repeat(60));

  const fullReport = await streamAnalysis(
    MONITORING_PROMPT(previousAnalysis.report, profileData.rawContent),
    "📈 REPORT DI MONITORAGGIO:",
  );

  const progressMatch = fullReport.match(/Score di progresso[:\s]+(\d+)/i);
  const progressScore = progressMatch ? parseInt(progressMatch[1] ?? "0", 10) : 0;

  const improvements = extractSection(fullReport, "Cosa è migliorato");
  const pendingActions = extractSection(fullReport, "Cosa è rimasto indietro");
  const newOpportunities = extractSection(
    fullReport,
    "Nuove opportunità",
  );

  return {
    analyzedAt: new Date().toISOString(),
    progressScore,
    improvements,
    pendingActions,
    newOpportunities,
    fullReport,
  };
}

function extractScores(report: string): AnalysisResult["scores"] {
  const extractScore = (section: string): number => {
    const patterns = [
      new RegExp(`${section}[^\\d]*(\\d+)/10`, "i"),
      new RegExp(`Score.*?${section}.*?(\\d+)/10`, "i"),
      new RegExp(`${section}.*?Score[:\\s]+(\\d+)`, "i"),
    ];
    for (const pattern of patterns) {
      const match = report.match(pattern);
      if (match?.[1]) return parseInt(match[1], 10);
    }
    return 0;
  };

  const headline = extractScore("headline");
  const summary = extractScore("about|summary");
  const visibility = extractScore("visibilità|visibility");
  const overall =
    headline && summary && visibility
      ? Math.round((headline + summary + visibility) / 3)
      : 0;

  return { headline, summary, visibility, overall };
}

function extractSection(text: string, sectionName: string): string[] {
  const regex = new RegExp(
    `${sectionName}[:\\s]*([\\s\\S]*?)(?=##|\\n\\n\\n|$)`,
    "i",
  );
  const match = text.match(regex);
  if (!match?.[1]) return [];

  return match[1]
    .split("\n")
    .map((line) => line.replace(/^[-*•]\s*/, "").trim())
    .filter((line) => line.length > 10);
}
