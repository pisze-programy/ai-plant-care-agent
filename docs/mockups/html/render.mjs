#!/usr/bin/env node
import { execFileSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const imagesDir = path.resolve(__dirname, "../images");
mkdirSync(imagesDir, { recursive: true });

const chromePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";

const targets = [
  { html: "01-home-rooms.html", png: "01-home-rooms.png", width: 393, height: 852, scale: 2 },
  { html: "02-chat-care.html", png: "02-chat-care.png", width: 393, height: 852, scale: 2 },
  { html: "03-camera-add-plant.html", png: "03-camera-add-plant.png", width: 393, height: 852, scale: 2 },
  { html: "04-plant-help.html", png: "04-plant-help.png", width: 393, height: 852, scale: 2 },
  { html: "05-room-journal.html", png: "05-room-journal.png", width: 393, height: 852, scale: 2 },
  { html: "06-settings.html", png: "06-settings.png", width: 393, height: 852, scale: 2 },
  { html: "07-language-sheet.html", png: "07-language-sheet.png", width: 393, height: 852, scale: 2 },
  { html: "08-polish-chat.html", png: "08-polish-chat.png", width: 393, height: 852, scale: 2 },
  { html: "00-all-screens-overview.html", png: "00-all-screens-overview.png", width: 1440, height: 1280, scale: 2 }
];

for (const t of targets) {
  const inputUrl = `file://${path.join(__dirname, t.html)}`;
  const outputPath = path.join(imagesDir, t.png);
  console.log(`Rendering ${t.png} (${t.width * t.scale}x${t.height * t.scale})...`);
  execFileSync(chromePath, [
    "--headless=new",
    `--window-size=${t.width},${t.height}`,
    `--force-device-scale-factor=${t.scale}`,
    "--hide-scrollbars",
    "--virtual-time-budget=2000",
    `--screenshot=${outputPath}`,
    inputUrl
  ], { stdio: "pipe" });
}

console.log("All 9 Savia consumer UI mockups rendered successfully.");
