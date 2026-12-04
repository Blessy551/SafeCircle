import fs from 'node:fs';
import path from 'node:path';

const ROOT = process.cwd();
const TARGET_DIRS = ['server/src', 'web/src', 'mobile/lib'];
const FORBIDDEN_WORDS = /\b(admin|warden|hostel)\b/gi;
const EMOJI_REGEX = /[\p{Extended_Pictographic}]/gu;

const violations = [];

function scanDir(dir) {
  if (!fs.existsSync(dir)) return;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      scanDir(full);
    } else if (/\.(ts|tsx|js|jsx|dart|css|html)$/.test(entry.name)) {
      const content = fs.readFileSync(full, 'utf8');
      const lines = content.split(/\r?\n/);
      lines.forEach((line, idx) => {
        const wordMatches = line.match(FORBIDDEN_WORDS);
        if (wordMatches) {
          violations.push(`${full}:${idx + 1}: forbidden word(s): ${wordMatches.join(', ')}`);
        }
        const emojiMatches = line.match(EMOJI_REGEX);
        if (emojiMatches) {
          violations.push(`${full}:${idx + 1}: emoji found: ${emojiMatches.join(' ')}`);
        }
      });
    }
  }
}

for (const rel of TARGET_DIRS) {
  scanDir(path.join(ROOT, rel));
}

if (violations.length > 0) {
  console.error('Repo scan failed:\n' + violations.join('\n'));
  process.exit(1);
}

console.log('Repo scan passed: no emoji or forbidden role words found.');
