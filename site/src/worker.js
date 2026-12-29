// minora.dhananjayan.com: the static site (public/) plus one endpoint,
// POST /api/feedback, which files a message from the feedback form as an
// issue in a private GitHub repository that only the developer can see.
//
// Secrets (set with `wrangler secret put`, never in this file):
//   GITHUB_TOKEN   fine-grained token: that one repository, Issues read/write
// Without GITHUB_TOKEN and with DRY_RUN = "1" (local testing), the endpoint
// returns the issue it would have filed instead of filing it.

const KINDS = {
  bug: "Something's not working",
  idea: "An idea",
  question: "A question",
  praise: "Kind words",
  other: "Something else",
};
const SYSTEMS = { windows: "Windows", mac: "Mac", none: "Not using it yet" };
const MAX_MESSAGE = 5000;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/api/feedback") {
      if (request.method !== "POST") return json({ ok: false, error: "Use the form." }, 405);
      return feedback(request, env);
    }
    return env.ASSETS.fetch(request);
  },
};

async function feedback(request, env) {
  let f;
  try {
    f = await request.formData();
  } catch {
    return json({ ok: false, error: "That didn't look like the form." }, 400);
  }
  const get = (k, max) => String(f.get(k) ?? "").trim().slice(0, max);

  // a field people never see: only robots fill it in. Pretend it worked.
  if (get("website", 200)) return json({ ok: true });
  // the page notes when it was opened: a reply faster than 2 s is a robot
  const opened = Number(get("t", 20));
  if (opened && Date.now() - opened < 2000) return json({ ok: true });

  const kind = KINDS[get("kind", 20)] ? get("kind", 20) : "other";
  const message = get("message", MAX_MESSAGE + 1);
  const email = get("email", 200);
  const wantsReply = get("reply", 5) === "yes" && email !== "";
  const os = SYSTEMS[get("os", 10)] ? get("os", 10) : "";
  const version = /^\d{1,3}(\.\d{1,3}){1,3}$/.test(get("v", 20)) ? get("v", 20) : "";

  if (message.length < 3) return json({ ok: false, error: "Please write a few words first." }, 400);
  if (message.length > MAX_MESSAGE)
    return json({ ok: false, error: `Please keep it under ${MAX_MESSAGE} characters.` }, 400);
  if (email && !/^[^\s@<>()]+@[^\s@<>()]+\.[^\s@<>()]+$/.test(email))
    return json({ ok: false, error: "That email address doesn't look right. You can also leave it empty." }, 400);

  // limits (only on messages that would be filed): per address, and for
  // everyone together, so a flood can't fill the inbox
  const ip = request.headers.get("CF-Connecting-IP") || "local";
  if (env.PER_IP && !(await env.PER_IP.limit({ key: ip })).success)
    return json({ ok: false, error: "That's a lot of messages at once. Please wait a minute and try again." }, 429);
  if (env.ALL && !(await env.ALL.limit({ key: "all" })).success)
    return json({ ok: false, error: "Lots of messages are arriving right now. Please try again in a minute." }, 429);

  const issue = {
    title: `${kind}: ${oneLine(message, 70)}`,
    body: [
      quote(message),
      "",
      "| | |",
      "|---|---|",
      `| Kind | ${KINDS[kind]} |`,
      `| Minora | ${version || "not given"} |`,
      `| System | ${os ? SYSTEMS[os] : "not given"} |`,
      `| Email | ${email ? safe(email) : "none"} |`,
      `| Wants a reply | ${wantsReply ? "**yes**" : "no"} |`,
    ].join("\n"),
    labels: [kind, ...(os === "windows" || os === "mac" ? [os] : []), ...(wantsReply ? ["needs-reply"] : [])],
  };

  if (!env.GITHUB_TOKEN) {
    if (env.DRY_RUN === "1") return json({ ok: true, dryRun: issue });
    return json({ ok: false, error: "The form isn't connected yet. Please try again later." }, 503);
  }
  const r = await fetch(`https://api.github.com/repos/${env.FEEDBACK_REPO}/issues`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.GITHUB_TOKEN}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "minora-feedback-form",
    },
    body: JSON.stringify(issue),
  });
  if (!r.ok) {
    console.log("GitHub said", r.status, await r.text());
    return json({ ok: false, error: "Sorry, it couldn't be sent just now. Please try again in a few minutes." }, 502);
  }
  return json({ ok: true });
}

// What people type is shown as written, but can't ping anyone (@name),
// link other issues (#12) or run as HTML.
function safe(s) {
  return s
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/@/g, "@\u200b").replace(/#(\d)/g, "#\u200b$1").replace(/\|/g, "\\|");
}
function quote(s) {
  return s.split(/\r?\n/).map((l) => "> " + safe(l)).join("\n");
}
function oneLine(s, n) {
  const l = s.replace(/\s+/g, " ").replace(/[@#]/g, "");
  return l.length > n ? l.slice(0, n - 1) + "…" : l;
}
function json(o, status = 200) {
  return new Response(JSON.stringify(o), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}
