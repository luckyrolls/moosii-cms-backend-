// Generate a Moosii-only seed migration from an authored screening document. Touches no database.
//   npm run gen:screening -- <number> <requires> <input.json> <output.sql>
//   npm run gen:screening -- 152 151 data/screening/screening-0-12-weeks.json migrations/152_screening_0_12_weeks_seed.sql
// Never regenerate a migration that has been applied: a new or changed document gets a new number.

import { readFileSync, writeFileSync } from "node:fs";
import { renderSeedSql } from "../screening/seedSql";

const [number, requires, input, output] = process.argv.slice(2);
if (!/^\d+$/.test(number ?? "") || !/^\d+$/.test(requires ?? "") || !input || !output) {
  console.error("Usage: npm run gen:screening -- <number> <requires> <input.json> <output.sql>");
  process.exit(1);
}
const sql = renderSeedSql(JSON.parse(readFileSync(input, "utf8")), { number, requires, input, output });
writeFileSync(output, sql); // LF, always
console.log(`wrote ${output}`);
