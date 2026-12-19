// Example Workflow script: build -> Anthropic review/repair -> Astra final pass -> final repair.
// Pass args: {repo: "/abs/path", spec: "/abs/spec.md", mode: "claims"|"arch"|"diff",
//             claims: "/abs/claims.md", include: ["results/tables"], base: "main"}
// Sequential on purpose (no fan-out). Untested against a live Workflow runner.

// CHANGE THESE to your own agent names. 'opus-builder' and 'opus-reviewer' are the author's
// names for "your builder agent" and "your Claude reviewer agent"; only 'astra-reviewer' ships
// with this repo.
const BUILDER = 'opus-builder'
const REVIEWER = 'opus-reviewer'
const ASTRA = 'astra-reviewer'

export const meta = {
  name: 'build-review-astra',
  description: 'builder builds, Claude reviewer reviews, astra-reviewer gives one final cross-family pass',
  phases: [
    { title: 'Build', detail: 'builder agent implements the spec' },
    { title: 'Review', detail: 'Claude reviewer agent refutes against the spec' },
    { title: 'Repair', detail: 'builder fixes review defects (max 2 rounds)' },
    { title: 'Astra', detail: 'astra-reviewer: GPT-6.3 Astra via codex, once' },
    { title: 'Final repair', detail: 'builder fixes Astra findings that were confirmed' },
  ],
}

const FINDINGS = {
  type: 'object',
  properties: {
    reviewer: { type: 'string' },
    nothing_found: { type: 'boolean' },
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          cite: { type: 'string' },
          problem: { type: 'string' },
          severity: { type: 'string', enum: ['blocker', 'major', 'minor'] },
        },
        required: ['cite', 'problem', 'severity'],
      },
    },
  },
  required: ['reviewer', 'findings'],
}

phase('Build')
await agent(`Implement the spec ${args.spec} in repo ${args.repo}. Run its acceptance check. ` +
  'Return paths and a one-paragraph summary.', { agentType: BUILDER, phase: 'Build' })

phase('Review')
let review = await agent(`Review repo ${args.repo} against spec ${args.spec}. Correctness and ` +
  'spec-conformance defects only.', { agentType: REVIEWER, schema: FINDINGS, phase: 'Review' })

phase('Repair')
for (let round = 1; round <= 2 && review && review.findings.length > 0; round++) {
  await agent(`Fix these review findings in ${args.repo}, re-run the acceptance check:\n` +
    JSON.stringify(review.findings), { agentType: BUILDER, phase: 'Repair', label: `repair-${round}` })
  review = await agent(`Re-review repo ${args.repo} against spec ${args.spec}.`,
    { agentType: REVIEWER, schema: FINDINGS, phase: 'Repair', label: `re-review-${round}` })
}

phase('Astra')
const flags = [
  `--mode ${args.mode}`,
  args.claims ? `--claims ${args.claims}` : '',
  args.base ? `--base ${args.base}` : '',
  args.include && args.include.length ? `--include ${args.include.join(' ')}` : '',
  `--spec ${args.spec}`,
].filter(Boolean).join(' ')
const astra = await agent(`Run codex_review.py on repo ${args.repo} with ${flags}. ` +
  'Map the relayed findings into the schema; keep [cite BAD] tags and any outside_paths warning in the problem text.',
  { agentType: ASTRA, schema: FINDINGS, phase: 'Astra' })

// Astra findings are unverified. PIPELINE.md has the orchestrating session check each one; inside a
// workflow the stand-in is a fresh reviewer agent that marks each finding confirmed or rejected.
// Run the workflow with args.stop_after_astra = true to do that check in the main loop instead.
phase('Final repair')
let confirmed = []
if (!args.stop_after_astra && astra && astra.findings && astra.findings.length > 0) {
  const checked = await agent(`Check each of these second-opinion findings against the code in ${args.repo}. ` +
    'Keep only findings you can confirm with file:line evidence; drop [cite BAD] ones unless you re-locate them:\n' +
    JSON.stringify(astra.findings), { agentType: REVIEWER, schema: FINDINGS, phase: 'Final repair', label: 'verify-astra' })
  confirmed = checked ? checked.findings : []
}
if (confirmed.length > 0) {
  await agent(`Fix these confirmed findings in ${args.repo} and run the acceptance check:\n` +
    JSON.stringify(confirmed), { agentType: BUILDER, phase: 'Final repair' })
}
return { review, astra, confirmed }
