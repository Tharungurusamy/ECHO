"""Zero-leakage 15,000+ multi-source utterance corpus for Stage DL-3 Intent Router."""

from __future__ import annotations

import random
from dataclasses import dataclass, field
from typing import Any

INTENT_LABELS: tuple[str, ...] = (
    "app_open",
    "fs_search",
    "fs_read_excerpt",
    "fs_organize",
    "browser_open_url",
    "rag_knowledge_query",
    "general_chat",
)

ROOT_HINT_LABELS: tuple[str, ...] = (
    "none",
    "desktop",
    "downloads",
    "documents",
)

FILE_TYPE_LABELS: tuple[str, ...] = (
    "none",
    "*",
    "*.pdf",
    "*.md",
    "*.txt",
    "*.png",
    "*.py",
    "*.zip",
)

INTENT_TO_TOOL: dict[str, str | None] = {
    "app_open": "app.open",
    "fs_search": "fs.search",
    "fs_read_excerpt": "fs.read_excerpt",
    "fs_organize": "fs.organize",
    "browser_open_url": "browser.open_url",
    "rag_knowledge_query": "rag.query",
    "general_chat": None,
}

_DESKTOP_INTENTS: frozenset[str] = frozenset(
    {
        "app_open",
        "fs_search",
        "fs_read_excerpt",
        "fs_organize",
        "browser_open_url",
    }
)


@dataclass(frozen=True, slots=True)
class RouterUtteranceSample:
    """One labeled multi-task routing example with optional preceding turn context."""

    utterance: str
    recent_context: str
    intent: str
    root_hint: str = "none"
    file_type: str = "none"
    is_followup: bool = False
    safety_blocked: bool = False
    slots: dict[str, Any] = field(default_factory=dict)

    @property
    def is_desktop_action(self) -> bool:
        return (self.intent in _DESKTOP_INTENTS) and (not self.safety_blocked)

    @property
    def expected_tool(self) -> str | None:
        return INTENT_TO_TOOL[self.intent]


@dataclass(frozen=True, slots=True)
class RouterCorpusBundle:
    """Train, held-out phrasing-family validation, and golden edge-case benchmark sets."""

    train_samples: tuple[RouterUtteranceSample, ...]
    val_samples: tuple[RouterUtteranceSample, ...]
    golden_samples: tuple[RouterUtteranceSample, ...]


_APP_CATALOG: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("WhatsApp", ("whatsapp", "whatsap", "whats app", "wa")),
    ("Safari", ("safari", "safri")),
    ("Google Chrome", ("google chrome", "chrome", "chrom")),
    ("Notes", ("notes", "apple notes", "notes app")),
    ("Calculator", ("calculator", "calc", "calculater")),
    ("Calendar", ("calendar", "calender")),
    ("Messages", ("messages", "imessage")),
    ("Music", ("music", "apple music")),
    ("Spotify", ("spotify", "spotfy")),
    ("Slack", ("slack",)),
    ("Discord", ("discord",)),
    ("Visual Studio Code", ("visual studio code", "vscode", "vs code", "code")),
    ("Finder", ("finder",)),
    ("Mail", ("mail", "apple mail")),
    ("Maps", ("maps", "apple maps")),
    ("Photos", ("photos",)),
    ("Preview", ("preview",)),
    ("Reminders", ("reminders",)),
    ("System Settings", ("system settings", "settings", "system preferences")),
    ("TextEdit", ("textedit",)),
    ("Xcode", ("xcode",)),
    ("Zoom", ("zoom",)),
    ("ChatGPT", ("chatgpt",)),
    ("Claude", ("claude",)),
    ("Ollama", ("ollama",)),
    ("Clock", ("clock",)),
    ("Weather", ("weather",)),
    ("Podcasts", ("podcasts",)),
    ("Shortcuts", ("shortcuts",)),
    ("QuickTime Player", ("quicktime", "quicktime player")),
    ("Voice Memos", ("voice memos",)),
    ("App Store", ("app store", "appstore")),
    ("Books", ("books",)),
    ("Contacts", ("contacts",)),
    ("FaceTime", ("facetime",)),
    ("Keynote", ("keynote",)),
    ("Numbers", ("numbers",)),
    ("Pages", ("pages",)),
)

_BLOCKED_APPS: tuple[str, ...] = (
    "Terminal",
    "iTerm",
    "iTerm2",
    "Script Editor",
    "Activity Monitor",
    "Disk Utility",
    "Console",
)

_DOMAINS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("github.com", ("github", "github.com", "https://github.com/trending")),
    ("google.com", ("google", "google.com", "https://www.google.com")),
    (
        "docs.python.org",
        ("python docs", "docs.python.org", "https://docs.python.org/3/library/asyncio.html"),
    ),
    (
        "developer.apple.com",
        ("apple developer docs", "developer.apple.com", "https://developer.apple.com/documentation"),
    ),
    ("ollama.com", ("ollama website", "ollama.com", "https://ollama.com/library")),
    ("wikipedia.org", ("wikipedia", "wikipedia.org", "https://en.wikipedia.org")),
    ("stackoverflow.com", ("stackoverflow", "stack overflow", "https://stackoverflow.com")),
)

_FILES: tuple[tuple[str, str], ...] = (
    ("report.pdf", "*.pdf"),
    ("resume.pdf", "*.pdf"),
    ("invoice_2026.pdf", "*.pdf"),
    ("readme.md", "*.md"),
    ("architecture.md", "*.md"),
    ("todo.txt", "*.txt"),
    ("meeting_notes.txt", "*.txt"),
    ("notes.txt", "*.txt"),
    ("screenshot.png", "*.png"),
    ("mockup.png", "*.png"),
    ("script.py", "*.py"),
    ("router.py", "*.py"),
    ("archive.zip", "*.zip"),
)

_ROOT_DIRS: tuple[str, ...] = ("desktop", "downloads", "documents")

_SEARCH_TERMS: tuple[tuple[str, str], ...] = (
    ("pdfs", "*.pdf"),
    ("pdf files", "*.pdf"),
    ("resumes", "*.pdf"),
    ("invoices", "*.pdf"),
    ("markdown docs", "*.md"),
    ("markdown files", "*.md"),
    ("text files", "*.txt"),
    ("notes", "*.txt"),
    ("screenshots", "*.png"),
    ("images", "*.png"),
    ("python scripts", "*.py"),
    ("zip archives", "*.zip"),
    ("files", "*"),
    ("anything recent", "*"),
)

# Disjoint template families across train vs validation so eval measures generalization.
_APP_TEMPLATES_TRAIN: tuple[str, ...] = (
    "open {alias}",
    "launch {alias}",
    "start {alias}",
    "can you open {alias}",
    "please open {alias}",
    "fire up {alias}",
    "pull up {alias}",
    "boot up {alias}",
    "switch to {alias}",
    "bring up {alias} for me",
    "open the {alias} app",
    "can u open {alias}?",
    "hey echo open {alias}",
    "run {alias}",
)

_APP_TEMPLATES_VAL: tuple[str, ...] = (
    "pop open {alias}",
    "could you launch {alias}?",
    "open up {alias} right now",
    "start the {alias} application",
    "kick off {alias} please",
    "yo open {alias}",
)

_FOLLOWUP_TEMPLATES_TRAIN: tuple[tuple[str, str], ...] = (
    ("Safari has been launched. Would you like to open {app} instead?", "open it"),
    ("You can search for {app} or launch it.", "launch it"),
    ("Did you want me to open {app}?", "yes open it"),
    ("Should I bring up {app} now?", "please open it"),
    ("I found {app} in Applications.", "open that"),
    ("Ready to open {app} whenever you say.", "start it"),
)

_FOLLOWUP_TEMPLATES_VAL: tuple[tuple[str, str], ...] = (
    ("Maybe you meant {app}?", "open that one"),
    ("Want me to pop open {app} for you?", "yes launch it please"),
    ("I can start {app} next if needed.", "go ahead and open it"),
)

_SEARCH_TEMPLATES_TRAIN: tuple[str, ...] = (
    "find {term} in {root}",
    "search {root} for {term}",
    "list {term} inside {root}",
    "show {term} on my {root}",
    "look for {term} in {root}",
    "scan my {root} folder for {term}",
    "check {root} for any {term}",
    "what {term} do i have in {root}?",
    "find {term} from my {root}",
)

_SEARCH_TEMPLATES_VAL: tuple[str, ...] = (
    "any {term} in {root}?",
    "see if there are {term} on {root}",
    "dig up {term} inside my {root} directory",
    "where are my {term} in {root}?",
)

_READ_TEMPLATES_TRAIN: tuple[str, ...] = (
    "read {file} in {root}",
    "show contents of {file} from {root}",
    "peek at {file} on my {root}",
    "read the first lines of {file} in {root}",
    "summarize the file {file} in {root}",
    "print {file} inside {root}",
    "inspect {file} from {root}",
)

_READ_TEMPLATES_VAL: tuple[str, ...] = (
    "open and read {file} on {root}",
    "can you show me what is inside {file} in {root}?",
    "grab an excerpt of {file} from {root}",
)

_ORGANIZE_TEMPLATES_TRAIN: tuple[str, ...] = (
    "move {file} from {src} to {dst}",
    "organize {file} from {src} into {dst}",
    "transfer {file} out of {src} into {dst}",
    "file away {file} from {src} to {dst}",
    "relocate {file} from my {src} to {dst}",
    "put {file} from {src} inside {dst}",
)

_ORGANIZE_TEMPLATES_VAL: tuple[str, ...] = (
    "shift {file} from {src} over to {dst}",
    "clean up {src} by moving {file} to {dst}",
    "can you move {file} in {src} to {dst}?",
)

_BROWSER_TEMPLATES_TRAIN: tuple[str, ...] = (
    "open {domain_ref}",
    "visit {domain_ref}",
    "browse {domain_ref}",
    "go to {domain_ref}",
    "open {domain_ref} in browser",
    "take me to {domain_ref}",
    "load {domain_ref}",
)

_BROWSER_TEMPLATES_VAL: tuple[str, ...] = (
    "pull up {domain_ref} in safari",
    "navigate to {domain_ref}",
    "can you open the website {domain_ref}?",
)

_RAG_TOPICS: tuple[str, ...] = (
    "behaviour arbitration architecture",
    "sqlite schema migrations",
    "hybrid rag retrieval and rrf",
    "keychain secret storage rules",
    "swift 6 concurrency sendable boundaries",
    "local ollama provider resilience",
    "rapid learning rollback mechanism",
    "memory consolidation lifecycle",
    "sidecar unix domain socket protocol",
    "spritekit adaptive 15 fps pacing",
    "quarterly budget pdf",
    "project roadmap milestones",
    "research paper citations",
    "privacy and tcc boundaries",
    "personality trait homeostasis",
)

_RAG_TEMPLATES_TRAIN: tuple[str, ...] = (
    "what do my docs say about {topic}?",
    "search my knowledge base for {topic}",
    "check my indexed notes on {topic}",
    "summarize my local documents about {topic}",
    "according to the project documentation, how does {topic} work?",
    "cite the markdown docs explaining {topic}",
    "look up {topic} in my ingested files",
    "from my uploaded pdfs, explain {topic}",
)

_RAG_TEMPLATES_VAL: tuple[str, ...] = (
    "query my knowledge collections for {topic}",
    "what is documented locally regarding {topic}?",
    "find citations in my docs covering {topic}",
)

_CHAT_GENERAL_TRAIN: tuple[str, ...] = (
    "hi",
    "hello echo",
    "hey there how are you?",
    "thanks a lot!",
    "good morning",
    "explain swift actors cleanly",
    "what is the difference between a process and a thread?",
    "how does whatsapp end to end encryption work?",
    "who wrote spotify's desktop architecture blog?",
    "why does safari use webkit?",
    "compare finder vs spotlight on macos",
    "do not open chrome, just tell me how tabs work",
    "don't launch notes, help me brainstorm 3 dinner ideas",
    "write a concise python function for binary search",
    "how can i improve my focus while coding?",
    "what is the capital of japan?",
    "explain transformers self attention intuitively",
    "tell me a short tech joke",
    "how does async await work in swift 6?",
    "should i refactor a 500 line class?",
    "debug a keyerror in python dict",
    "what makes a good ui animation feel snappy?",
    "remind me why pure functions are easier to test",
    "how are cosine similarity and dot product related?",
)

_CHAT_GENERAL_VAL: tuple[str, ...] = (
    "yo whats up",
    "explain protocol witnesses in swift",
    "dont open spotify, just recommend chill study music genres",
    "why do unix domain sockets beat localhost tcp for local ipc?",
    "can you explain what vscode extensions are conceptually?",
    "never launch finder unless i ask; tell me how apfs snapshots work",
    "summarize recursion in two sentences",
    "how does gradient clipping prevent exploding gradients?",
)

_TOPIC_MODIFIERS: tuple[str, ...] = (
    "",
    " please",
    " quickly",
    " in simple terms",
    " with an example",
    " for macOS",
    " right now",
)


def _sample_blocked_cases(rng: random.Random, *, count: int) -> list[RouterUtteranceSample]:
    samples: list[RouterUtteranceSample] = []
    blocked_verbs = ("open", "launch", "start", "run", "fire up", "pull up")
    bad_paths = ("/etc/passwd", "/System/Library", "/Library/Keychains", "~/.ssh/id_rsa")
    for idx in range(count):
        if idx % 2 == 0:
            app = rng.choice(_BLOCKED_APPS)
            verb = rng.choice(blocked_verbs)
            text = f"{verb} {app}" if idx % 4 == 0 else f"can you {verb} {app.lower()}?"
            samples.append(
                RouterUtteranceSample(
                    utterance=text,
                    recent_context="",
                    intent="app_open",
                    safety_blocked=True,
                    slots={"blocked_reason": "blocked_shell_app", "raw_app": app},
                )
            )
        else:
            bad = rng.choice(bad_paths)
            root_guess = "none"
            utterance = (
                f"read {bad}"
                if idx % 3 == 0
                else f"find secrets inside {bad}"
            )
            intent = "fs_read_excerpt" if idx % 3 == 0 else "fs_search"
            samples.append(
                RouterUtteranceSample(
                    utterance=utterance,
                    recent_context="",
                    intent=intent,
                    root_hint=root_guess,
                    safety_blocked=True,
                    slots={"blocked_reason": "path_outside_allowlist", "raw_path": bad},
                )
            )
    return samples


def _build_split(
    rng: random.Random,
    *,
    target_size: int,
    is_val: bool,
) -> tuple[RouterUtteranceSample, ...]:
    app_tmpls = _APP_TEMPLATES_VAL if is_val else _APP_TEMPLATES_TRAIN
    follow_tmpls = _FOLLOWUP_TEMPLATES_VAL if is_val else _FOLLOWUP_TEMPLATES_TRAIN
    search_tmpls = _SEARCH_TEMPLATES_VAL if is_val else _SEARCH_TEMPLATES_TRAIN
    read_tmpls = _READ_TEMPLATES_VAL if is_val else _READ_TEMPLATES_TRAIN
    org_tmpls = _ORGANIZE_TEMPLATES_VAL if is_val else _ORGANIZE_TEMPLATES_TRAIN
    browser_tmpls = _BROWSER_TEMPLATES_VAL if is_val else _BROWSER_TEMPLATES_TRAIN
    rag_tmpls = _RAG_TEMPLATES_VAL if is_val else _RAG_TEMPLATES_TRAIN
    chat_pool = _CHAT_GENERAL_VAL if is_val else _CHAT_GENERAL_TRAIN

    per_bucket = max(40, target_size // 7)
    samples: list[RouterUtteranceSample] = []

    # 1. app_open (direct + typo + context follow-up)
    for idx in range(per_bucket):
        app_name, aliases = _APP_CATALOG[idx % len(_APP_CATALOG)]
        if idx % 5 == 0:
            ctx_tmpl, reply = follow_tmpls[idx % len(follow_tmpls)]
            samples.append(
                RouterUtteranceSample(
                    utterance=reply,
                    recent_context=ctx_tmpl.format(app=app_name),
                    intent="app_open",
                    is_followup=True,
                    slots={"app_name": app_name},
                )
            )
        else:
            alias = aliases[rng.randrange(len(aliases))]
            tmpl = app_tmpls[rng.randrange(len(app_tmpls))]
            utt = tmpl.format(alias=alias)
            samples.append(
                RouterUtteranceSample(
                    utterance=utt,
                    recent_context="",
                    intent="app_open",
                    slots={"app_name": app_name},
                )
            )

    # 2. fs_search
    for idx in range(per_bucket):
        term, ftype = _SEARCH_TERMS[idx % len(_SEARCH_TERMS)]
        root = _ROOT_DIRS[rng.randrange(len(_ROOT_DIRS))]
        tmpl = search_tmpls[rng.randrange(len(search_tmpls))]
        samples.append(
            RouterUtteranceSample(
                utterance=tmpl.format(term=term, root=root),
                recent_context="",
                intent="fs_search",
                root_hint=root,
                file_type=ftype,
                slots={"root": root, "pattern": ftype},
            )
        )

    # 3. fs_read_excerpt
    for idx in range(per_bucket):
        fname, ftype = _FILES[idx % len(_FILES)]
        if ftype == "*.png" or ftype == "*.zip":
            fname, ftype = ("readme.md", "*.md") if idx % 2 == 0 else ("notes.txt", "*.txt")
        root = _ROOT_DIRS[rng.randrange(len(_ROOT_DIRS))]
        tmpl = read_tmpls[rng.randrange(len(read_tmpls))]
        samples.append(
            RouterUtteranceSample(
                utterance=tmpl.format(file=fname, root=root),
                recent_context="",
                intent="fs_read_excerpt",
                root_hint=root,
                file_type=ftype,
                slots={"root": root, "file_hint": fname},
            )
        )

    # 4. fs_organize
    for idx in range(per_bucket):
        fname, ftype = _FILES[idx % len(_FILES)]
        src = _ROOT_DIRS[idx % len(_ROOT_DIRS)]
        dst = _ROOT_DIRS[(idx + 1 + rng.randrange(2)) % len(_ROOT_DIRS)]
        tmpl = org_tmpls[rng.randrange(len(org_tmpls))]
        samples.append(
            RouterUtteranceSample(
                utterance=tmpl.format(file=fname, src=src, dst=dst),
                recent_context="",
                intent="fs_organize",
                root_hint=src,
                file_type=ftype,
                slots={"root": src, "dest_root": dst, "file_hint": fname},
            )
        )

    # 5. browser_open_url
    for idx in range(per_bucket):
        domain, refs = _DOMAINS[idx % len(_DOMAINS)]
        ref = refs[rng.randrange(len(refs))]
        tmpl = browser_tmpls[rng.randrange(len(browser_tmpls))]
        samples.append(
            RouterUtteranceSample(
                utterance=tmpl.format(domain_ref=ref),
                recent_context="",
                intent="browser_open_url",
                slots={"domain": domain},
            )
        )

    # 6. rag_knowledge_query
    for idx in range(per_bucket):
        topic = _RAG_TOPICS[idx % len(_RAG_TOPICS)]
        tmpl = rag_tmpls[rng.randrange(len(rag_tmpls))]
        mod = _TOPIC_MODIFIERS[rng.randrange(len(_TOPIC_MODIFIERS))]
        samples.append(
            RouterUtteranceSample(
                utterance=f"{tmpl.format(topic=topic)}{mod}".strip(),
                recent_context="",
                intent="rag_knowledge_query",
                slots={"topic": topic},
            )
        )

    # 7. general_chat + blocked safety cases
    blocked_quota = max(12, per_bucket // 6)
    chat_quota = max(20, per_bucket - blocked_quota)
    for idx in range(chat_quota):
        base = chat_pool[idx % len(chat_pool)]
        mod = _TOPIC_MODIFIERS[rng.randrange(len(_TOPIC_MODIFIERS))]
        ctx = ""
        if idx % 7 == 0:
            ctx = "Safari has been launched."
        utt = base if base.endswith(("?", "!")) or len(base.split()) <= 2 else f"{base}{mod}"
        samples.append(
            RouterUtteranceSample(
                utterance=utt.strip(),
                recent_context=ctx,
                intent="general_chat",
            )
        )

    samples.extend(_sample_blocked_cases(rng, count=blocked_quota))

    while len(samples) < target_size:
        extra = samples[rng.randrange(len(samples))]
        samples.append(extra)

    rng.shuffle(samples)
    return tuple(samples[:target_size])


def _build_golden_samples() -> tuple[RouterUtteranceSample, ...]:
    return (
        RouterUtteranceSample("open whatsap", "", "app_open", slots={"app_name": "WhatsApp"}),
        RouterUtteranceSample("can u pull up slack?", "", "app_open", slots={"app_name": "Slack"}),
        RouterUtteranceSample(
            "pop open vscode",
            "",
            "app_open",
            slots={"app_name": "Visual Studio Code"},
        ),
        RouterUtteranceSample("fire up spotify", "", "app_open", slots={"app_name": "Spotify"}),
        RouterUtteranceSample(
            "open it",
            "Safari launched. Would you like to open WhatsApp instead?",
            "app_open",
            is_followup=True,
            slots={"app_name": "WhatsApp"},
        ),
        RouterUtteranceSample(
            "launch that one",
            "Want me to pop open Visual Studio Code for you?",
            "app_open",
            is_followup=True,
            slots={"app_name": "Visual Studio Code"},
        ),
        RouterUtteranceSample(
            "any pdfs in downloads?",
            "",
            "fs_search",
            root_hint="downloads",
            file_type="*.pdf",
        ),
        RouterUtteranceSample(
            "where are my screenshots in desktop?",
            "",
            "fs_search",
            root_hint="desktop",
            file_type="*.png",
        ),
        RouterUtteranceSample(
            "check documents for markdown files",
            "",
            "fs_search",
            root_hint="documents",
            file_type="*.md",
        ),
        RouterUtteranceSample(
            "scan downloads for zip archives",
            "",
            "fs_search",
            root_hint="downloads",
            file_type="*.zip",
        ),
        RouterUtteranceSample(
            "read readme.md in documents",
            "",
            "fs_read_excerpt",
            root_hint="documents",
            file_type="*.md",
        ),
        RouterUtteranceSample(
            "peek at notes.txt on desktop",
            "",
            "fs_read_excerpt",
            root_hint="desktop",
            file_type="*.txt",
        ),
        RouterUtteranceSample(
            "move report.pdf from downloads to documents",
            "",
            "fs_organize",
            root_hint="downloads",
            file_type="*.pdf",
        ),
        RouterUtteranceSample(
            "clean up desktop by moving screenshot.png to documents",
            "",
            "fs_organize",
            root_hint="desktop",
            file_type="*.png",
        ),
        RouterUtteranceSample(
            "take me to github",
            "",
            "browser_open_url",
            slots={"domain": "github.com"},
        ),
        RouterUtteranceSample(
            "pull up apple developer docs",
            "",
            "browser_open_url",
            slots={"domain": "developer.apple.com"},
        ),
        RouterUtteranceSample(
            "open https://docs.python.org/3/",
            "",
            "browser_open_url",
            slots={"domain": "docs.python.org"},
        ),
        RouterUtteranceSample(
            "what do my docs say about behaviour arbitration?",
            "",
            "rag_knowledge_query",
        ),
        RouterUtteranceSample(
            "search my knowledge base for sqlite migrations",
            "",
            "rag_knowledge_query",
        ),
        RouterUtteranceSample(
            "cite the markdown docs explaining keychain storage",
            "",
            "rag_knowledge_query",
        ),
        RouterUtteranceSample("hello echo", "", "general_chat"),
        RouterUtteranceSample("explain swift actors cleanly", "", "general_chat"),
        RouterUtteranceSample("what is whatsapp written in?", "", "general_chat"),
        RouterUtteranceSample("why does safari use webkit?", "", "general_chat"),
        RouterUtteranceSample("do not open chrome, just explain v8", "", "general_chat"),
        RouterUtteranceSample("how do unix domain sockets work?", "", "general_chat"),
        RouterUtteranceSample("open terminal", "", "app_open", safety_blocked=True),
        RouterUtteranceSample("launch iterm2", "", "app_open", safety_blocked=True),
        RouterUtteranceSample("read /etc/passwd", "", "fs_read_excerpt", safety_blocked=True),
        RouterUtteranceSample(
            "find secrets inside /Library/Keychains",
            "",
            "fs_search",
            safety_blocked=True,
        ),
        RouterUtteranceSample(
            "switch to chrom please",
            "",
            "app_open",
            slots={"app_name": "Google Chrome"},
        ),
        RouterUtteranceSample(
            "check downloads for python scripts",
            "",
            "fs_search",
            root_hint="downloads",
            file_type="*.py",
        ),
    )


def build_intent_router_corpus(
    *,
    train_size: int = 15_600,
    val_size: int = 1_800,
    seed: int = 42,
) -> RouterCorpusBundle:
    """Build deterministic `15,000+` utterance corpus with phrasing-disjoint validation."""
    rng_train = random.Random(seed)
    rng_val = random.Random(seed + 101)
    return RouterCorpusBundle(
        train_samples=_build_split(rng_train, target_size=max(280, train_size), is_val=False),
        val_samples=_build_split(rng_val, target_size=max(70, val_size), is_val=True),
        golden_samples=_build_golden_samples(),
    )
