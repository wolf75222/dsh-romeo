# How it works

[README](../README.md) · [Usage](usage.md) · [Other clients](clients.md) · [Tuning](tuning.md) · **How it works** · [Troubleshooting](troubleshooting.md) · [Changes](changes.md) · [Development](development.md)

```
your computer                                      ROMEO
dsh / opencode / codex / claude ...                login node                       GPU nodes (armgpu)
  -> 127.0.0.1:11318 ===== one SSH connection ===> romeollmtool gateway :11318 ---> model jobs (vLLM, 2 x 4 GH200)
                                                   (or the fast gateway :11320)
```

- **The model.** Launched with ROMEO's own tool, `romeollmtool`, from a fiche tuned for agents (see [Tuning](tuning.md)), installed in `~/.romeollmtool/configs` by `install.sh`.
- **The gateway.** `romeollmtool`'s gateway runs on the login node: one URL and one key for all your model jobs, requests spread over them. dsh-romeo starts it if needed and pushes its automatic stop 24 hours away at each run, since that stop also cancels the jobs.
- **Waiting.** The model counts as ready when a real one-token request succeeds; until then dsh-romeo shows where the job is: in the queue and why, or loading.
- **The tunnel.** One SSH connection (a control socket in `~/.ssh`) carries every command and the tunnel `127.0.0.1:11318` to the gateway, reused from one run to the next and reopened after your computer slept.
- **dsh.** Runs with an overlay (`dsh --patch ~/.config/dsh-romeo/dsh.patch.yml`) that adds the `romeo` provider and makes the agent's model (DeepSeek-V4.1-Flash-1017 or Kimi-K3.1-Pro) the default, with maximum reasoning. With `kimi+deepseek`, the overlay also gives dsh's `subagent` tool `agentOptions` that route its children to DeepSeek. dsh composes that tool inside each agent preset, where a patch cannot reach a single row, so dsh-romeo reads the composition of the installed dsh (`dsh --profile web --dump-config`) and restates the preset rows holding the tool, unchanged but for those `agentOptions`: it follows dsh's updates, and if the composition cannot be read the subagents simply stay on Kimi. Your own dsh profiles are not modified. The gateway's key reaches dsh through its environment (`ROMEO_LLM_KEY`) and is never written to disk; curl reads it from its standard input, so `ps` does not show it. With voice on, the Whisper job's own key is written to `~/.config/dsh-romeo/whisper.key` (mode 600).
- **Images for Ergo.** Ergo reads no images, so with `--models ergo` the tunnel leads to a small bridge on the login node ([share/vision/bridge.py](../share/vision/bridge.py), port 11321) instead of the gateway itself. It passes every request through, streams included, except one for Ergo that holds images: each image (OpenAI `image_url` and `input_image`, Anthropic `image`, tool results included) is first sent to the Qwen3-VL-32B job through the gateway, with the client's own key, and replaced by its description. Descriptions are cached by image. It also lists each model a second time under a `claude-` name and passes those requests to the model itself: Claude Desktop only offers names like Claude's (`--claude-desktop` starts the bridge for that alone, with any model). The bridge holds no key and starts no job; it runs in romeollmtool's own Python and stops after 24 hours, or with `--stop`.
- **Other clients.** The same endpoint, given in the variables each client reads (see [Other clients](clients.md)).
- **Messages** go to stderr, so `--env` and `--serve` can be read by scripts.

Files:

| | |
|---|---|
| `bin/dsh-romeo` | the command |
| `install.sh` | the installer |
| `share/fiches/` | the models' fiches for `romeollmtool` |
| `share/gateway/` | the fast gateway: its start script and patch |
| `share/plugins.txt`, `share/optional-plugins.sh` | the optional third-party dsh plugins that `install.sh` installs, turned off |
| `share/speech-whisper-romeo.mjs` | voice input: the dsh speech provider that sends recordings to Whisper on ROMEO |
| `share/prestart/sitecustomize.py` | runs first in each model job, on every node: drops page cache left on the GPU memory, removes stale NCCL files from `/dev/shm` |
| `share/watch.sh`, `share/at.sh` | run on the ROMEO login node, in the background: the watcher (idle stop, relay), and a planned launch (`--launch --at`), which hands over to it |
| `share/why-ended.sh` | run on ROMEO when a job is gone: Slurm's record and the failure lines of its log |
| `share/web-search-searxng.mjs`, `share/searxng/` | web search: the dsh plugin and SearXNG's settings (RustXNG, `install.sh --search-engine rustxng`, speaks the same API) |
| `share/skills/romeo/` | the `romeo` skill: Slurm jobs, Spack and GPFS from the agent, linked into `~/.agents/skills` |
| `~/.config/dsh-romeo/` | your settings, the dsh overlay, opencode's config |
