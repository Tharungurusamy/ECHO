"""Human-readable, secret-redacted outcome reporting for agent tasks (`PHASE-N N3`)."""

from __future__ import annotations

from dataclasses import dataclass

from echo_core.agents.types import TaskRecord, TaskStatus, TaskStepStatus
from echo_core.logging_utils import redact_secrets


@dataclass(frozen=True, slots=True)
class TaskExecutionReport:
    """Structured final report summarizing executed, failed, or cancelled task steps."""

    task_id: str
    goal: str
    status: TaskStatus
    completed_steps: int
    total_steps: int
    summary: str


class Reporter:
    """Produces clean, non-secret task outcome summaries from `TaskRecord`."""

    def build_report(self, task: TaskRecord) -> TaskExecutionReport:
        total = len(task.steps)
        completed = sum(1 for step in task.steps if step.status is TaskStepStatus.COMPLETED)

        if task.status is TaskStatus.COMPLETED:
            base = (
                f"Completed task '{task.goal}' ({completed}/{total} steps verified cleanly)."
            )
            highlights: list[str] = []
            for step in task.steps:
                if step.status is not TaskStepStatus.COMPLETED or not isinstance(step.output, dict):
                    continue
                out = step.output
                if step.tool_name == "fs.search":
                    matches = out.get("matches") or []
                    if matches:
                        preview = ", ".join(str(m).rsplit("/", 1)[-1] for m in matches[:8])
                        more = f" (+{len(matches) - 8} more)" if len(matches) > 8 else ""
                        highlights.append(f"Found {len(matches)} file(s): {preview}{more}")
                    else:
                        highlights.append("Found 0 matching files.")
                elif step.tool_name == "fs.read_excerpt" and out.get("excerpt"):
                    highlights.append(str(out["excerpt"])[:400])
                elif step.tool_name == "fs.organize" and out.get("moved"):
                    highlights.append(f"Moved to {out.get('dest_path', '')}")
                elif step.tool_name == "app.open" and out.get("app_name"):
                    highlights.append(f"Opened {out['app_name']}")
                elif step.tool_name == "browser.open_url" and out.get("url"):
                    highlights.append(f"Opened {out['url']}")
                elif step.tool_name == "rag.query":
                    hits = out.get("hits") or []
                    highlights.append(f"Found {len(hits)} indexed knowledge hit(s)")
                elif step.tool_name == "web.wikipedia":
                    hits = out.get("hits") or []
                    if hits:
                        top = hits[0]
                        extract = str(top.get("extract") or top.get("snippet") or "")[:360]
                        title = top.get("title", "Result")
                        url = top.get("url", "")
                        highlights.append(f"Wikipedia — {title}: {extract}\n{url}")
                    else:
                        highlights.append("No Wikipedia articles matched that query.")
                elif step.tool_name == "web.search":
                    hits = out.get("hits") or []
                    if hits:
                        top_lines = [
                            f"• {h.get('title', 'Result')}: "
                            f"{str(h.get('snippet') or '')[:140]} ({h.get('url', '')})"
                            for h in hits[:3]
                        ]
                        highlights.append("\n".join(top_lines))
                    else:
                        highlights.append("No web results found.")
                elif step.tool_name == "web.fetch_page":
                    title = out.get("title") or out.get("final_url") or "Page"
                    excerpt = str(out.get("excerpt") or "")[:380]
                    highlights.append(f"{title}:\n{excerpt}\n{out.get('final_url', '')}")
                elif step.tool_name == "fs.write_file" and out.get("path"):
                    launched_note = " and opened it" if out.get("opened") else ""
                    highlights.append(
                        f"Wrote {out['path']} ({out.get('byte_size', 0)} bytes){launched_note}"
                    )
                elif step.tool_name == "project.create" and out.get("directory"):
                    files = out.get("created_files") or []
                    entry = out.get("entry_path") or out["directory"]
                    entry_name = str(entry).rsplit("/", 1)[-1]
                    launched_note = (
                        f" and opened {entry_name}"
                        if out.get("launched")
                        else ""
                    )
                    highlights.append(
                        f"Created {out.get('title', 'project')} in {out['directory']} "
                        f"({len(files)} file(s)){launched_note}"
                    )
                elif step.tool_name == "fs.list_tree":
                    items = out.get("items") or []
                    highlights.append(
                        f"Listed {len(items)} Workspace item(s) under {out.get('root', '')}"
                    )
                elif step.tool_name == "code.run":
                    code_val = out.get("exit_code", 0)
                    interp = out.get("interpreter", "code")
                    stdout_preview = str(out.get("stdout") or "").strip()[:300]
                    stderr_preview = str(out.get("stderr") or "").strip()[:240]
                    status_note = f"{interp} exited {code_val} ({out.get('duration_ms', 0)} ms)"
                    if stdout_preview:
                        status_note += f"\n{stdout_preview}"
                    elif stderr_preview:
                        status_note += f"\n{stderr_preview}"
                    highlights.append(status_note)
            summary = base if not highlights else f"{base}\n" + "\n".join(highlights)
        elif task.status is TaskStatus.CANCELLED:
            reason = redact_secrets(task.error_message) if task.error_message else "Cancelled."
            summary = (
                f"Cancelled task '{task.goal}' after {completed}/{total} completed steps: "
                f"{reason}"
            )
        elif task.status is TaskStatus.FAILED:
            failed_step = next(
                (s for s in task.steps if s.status is TaskStepStatus.FAILED),
                None,
            )
            reason = redact_secrets(
                (failed_step.error_message if failed_step else None)
                or task.error_message
                or "Step execution failed."
            )
            step_label = (
                f"step {failed_step.step_index + 1} ('{failed_step.title}')"
                if failed_step
                else "execution"
            )
            summary = (
                f"Failed task '{task.goal}' at {step_label} "
                f"({completed}/{total} completed): {reason}"
            )
        else:
            summary = (
                f"Task '{task.goal}' is currently '{task.status.value}' ({completed}/{total})."
            )

        return TaskExecutionReport(
            task_id=task.id,
            goal=task.goal,
            status=task.status,
            completed_steps=completed,
            total_steps=total,
            summary=redact_secrets(summary),
        )
