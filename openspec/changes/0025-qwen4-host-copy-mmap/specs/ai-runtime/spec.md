## ADDED Requirements

### Requirement: Qwen4 Loads Without a Host Anonymous Weights Copy

The Qwen4 recipe entries SHALL carry `--load-mode mmap` and
`--cache-ram 0`. `configure-lemonade.sh` SHALL pin both flags
idempotently on every start in both `recipe_options.json` layouts,
without altering other entries. `verify.sh` SHALL fail if a present
Qwen4 entry lacks either flag.

#### Scenario: Qwen4 serves with file-backed host tensors

- **WHEN** the operator applies the change, restarts
  `lemonade.service`, and Qwen4 loads through Lemonade
- **THEN** the llama-server process shows `RssAnon + VmSwap` well
  under 1 GiB (vs 16.93 GiB before), any host-tensor residency is
  `RssFile` (evictable clean pages), and a chat completion succeeds

#### Scenario: Re-running the configure script is a no-op

- **WHEN** `configure-lemonade.sh` runs twice against the same
  `recipe_options.json`
- **THEN** the file is byte-identical after the second run and
  non-Qwen4 entries are unchanged

#### Scenario: verify.sh catches a lost pin

- **WHEN** a Qwen4 `recipe_options.json` entry exists without
  `--load-mode mmap` or with `--cache-ram` other than 0
- **THEN** `llm-lemonade/verify.sh` exits non-zero naming the
  Qwen4 host-copy guard
