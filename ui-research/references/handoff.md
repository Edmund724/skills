## Handoff

Deliver a handoff prompt instead of the report when the user's request points to someone else doing the work: "hand this off", "make a handoff", "a prompt for another agent", "I'll paste it into a new session". This also applies when they ask after reading the report ("sounds good, make me a handoff"). Use the research you have, don't redo it.

If the request doesn't point there, deliver the report and don't add a handoff.

**Make it a markdown artifact.** Use your artifact tool if you have one, otherwise save a `.md` file and link to it. The artifact contains only the prompt, because the user copies all of it and pastes it themselves. Don't start the other agent, and don't repeat the prompt in chat.

**Write it for a highly capable agent you trust.** It's as good as you are, it just wasn't here. Give it what it can't find out alone, and leave the rest to its judgment:

- **Give**: the goal and why it matters, the decisions already made with their reasons, the findings with their values and links, the files to start from, what the user said they want or don't want.
- **Leave out**: step-by-step implementation instructions. A rigid plan makes a good agent follow it even when the code in front of it shows a better way. The project's own rules (its CLAUDE.md or AGENTS.md, tests, and conventions) still apply in full, so point to them rather than restating them.
- **Keep the line clear** between what's decided and what's up to them. Everything you leave open is theirs to decide, so say what matters there rather than how to do it.

It has to make sense without this conversation: no "as discussed", no "the second option", full paths and URLs. Keep it under 500 words.

```markdown
# <What to build, as a goal>

<Two or three sentences: what we're making, who it's for, and why now.>

## Where things are
<The files, libraries, and tokens that matter, with paths.>

## What we decided
<Each decision with its reason and its exact values.>

## What the research showed
<The findings behind those decisions, each with a link. Include what surprised you.>

## Up to you
<The open questions, and what a great answer would feel like.>
```

Leave out a section that has nothing in it. In chat, reply with only the link and one sentence on what you left up to the agent. They're about to read the prompt, so a summary makes them read it twice.
