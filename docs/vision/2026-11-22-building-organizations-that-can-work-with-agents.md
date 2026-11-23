---
title: Building organizations that can work with agents
author: Mike Hostetler
status: draft
date: 2026-11-22
---

# Building organizations that can work with agents

I want to build a system where I can give an agent a piece of work on Monday, walk away, and review the result on Tuesday. I want to see what it did, what it delegated, and what evidence it found. If it needed a decision from me, I want to know what was at stake and what could proceed while it waited. If the machine restarted overnight, I want the work to resume with the same limits and enough history to tell which actions already took effect.

Then I want to do something more valuable. When the same work comes up next week, I want the organization to apply what we learned this week.

That is the future I am building toward with Jido and Jidoka. I want people to be able to lead teams of agents, trust them with more responsibility as the evidence improves, and change how the team works without losing control of the result.

## Someone has to own how the work gets done

In my Chief Agent Officer essay, I wrote about what happens when each department adds AI on its own. Support gets a chatbot. Sales gets a lead qualification agent. Finance automates reporting. Each tool can look productive while the handoffs between departments still depend on people chasing down answers. Cheaper intelligence makes it easier to start more work. It does little by itself to help an organization decide which work to start, who can make the decision, or how to tell if the work helped. [Orchestrating Intelligence](https://mike-hostetler.com/blog/orchestrating-intelligence-why-every-company-will-have-a-chief-agent-officer-y4EQpjr9)

I still think every company that uses agents seriously needs someone accountable for those choices. In a small team, that person may be the founder. In a larger organization, the responsibility may need a dedicated officer. The job is to design the handoffs, set decision rights, allocate people’s time and compute, and change the process when the results show a problem.

John Suh’s agent platform thesis adds an important possibility. Agents could change the applications people use as easily as they change the procedure behind them. Two firms could start with the same review app and adapt it to the way each firm works. I want that capability. I start with the work and the people who own it because those decisions tell us what the software must let people change and what it must protect. My vision can work across existing systems and several platforms, even if his prediction of one dominant application layer never comes true. [John Suh’s post](https://x.com/john_ssuh/status/2124336124172935336) · [Blueprint and original attachments](../research/2026-11-21-john-suh-agent-platform-thesis.md)

## Make delegation explicit

When I delegate to a person, I try to give them the outcome, the context they need, and room to make decisions. I want the same relationship with an agent. In Jidoka, the planned **Work Contract** records the goal, who asked for it, who owns the result, what authority is available, and what evidence will show it is done. It also carries limits for time, model use, and cost. A request in Chat can get a default contract without asking the person to fill out a form.

The contract lasts across execution attempts. An agent may try one approach, or a delegator may ask several workers for candidates and select one. Each attempt uses part of the same budget. A result can be ready for review while the work is still open. The delegator can accept it or return it with specific feedback.

I want authority to narrow as work moves down the tree. If I authorize my main agent to read customer records and draft a response, it can assign a worker to inspect one record. The worker cannot acquire permission to send the response just because sending would finish the task faster. Access to a file, permission to call a service, and approval to make a change must have clear owners. I want the system to enforce those decisions when an action runs. A skill can teach the procedure. The server has to enforce its limits. [Jidoka organization plan](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md)

## Make failure visible and recovery routine

I chose Elixir and the BEAM for Jido because long-running systems have to handle concurrent work, failures, and restarts as normal events. Jido represents agents as state and behavior. A supervised process runs the agent, receives signals, and carries out effects through the runtime. This gives me a place to test a decision separately from the network call or file write that follows it. I can use a model for a judgment call and ordinary code for steps with clear rules. [Jido 2.0 release essay](https://jido.run/blog/jido-2-0-is-here)

A process restart contains a failure. The work still needs a durable record of what was requested, what the agent already tried, and which effects took place. If the same failure repeats, I want the system to stop and open work to find the cause. A retry can restore service. A change to the procedure can prevent the next failure.

Jido is the open-source foundation for building agent systems. The **Jidoka Work System** defines how to assign, verify, and improve the work. **Jidoka** is the agent server where I want those rules enforced during execution. My first audience is Jido builders who run their own agents and can tell me where the method holds up under real work.

## Give people a place to decide

I want to start in Chat because I can explain what I need in my own words. A Workspace gives that conversation a durable place for files, artifacts, and ongoing work. One main agent can bring in specialists as needed. I want to see their individual attempts when I investigate a result. On an ordinary day, I want to see what needs my attention and why.

This is where the idea of **andon** matters to me. A call reports an abnormal condition and lets safe, reversible work continue within its limits. A stop pauses work when an agent needs authority, reaches a limit, or cannot take the next action safely. Jidoka’s planned Andon board brings stops and returned work together so I can act without finding the right conversation first. A review should show the evidence, the decision requested, and the exact version under review. [Jidoka organization plan](../plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md)

The measure I want to improve is **accepted Work Contracts per hour of human attention**. Count the time people spend reviewing work and resolving stops. Watch the defects that escape review per accepted contract. If those defects increase, faster reviews have moved cost downstream. I want evidence of better work and fewer unnecessary interruptions.

## Let successful work become a better process

Consider a team that reviews supplier invoices. The first time, I might ask an agent to compare an invoice with the purchase order and prepare a recommendation. A worker checks the records. The result includes source links, the discrepancy, and the action proposed. The person with authority decides what happens.

When it works several times, I want the team to make the procedure reusable. An invoice event can start the work. Code can check the totals. An agent can explain a discrepancy. A person can approve an exception from a focused review screen. The team can ask an agent to propose a change to the checklist or the screen, test it on known cases, and approve the next version. A completed review still shows which version applied when the person made the decision.

That is the part of John’s proposal I most want to test. Can a team improve its own software while it improves its work? I would start with one event source, one workflow, and one review interface. Keep the source records in the systems that own them. Give the agent the specific access it needs and keep the evidence and decisions in the work history. Prove that duplicate events do not create duplicate work, that the run can recover after a restart, and that a change to the review screen affects the next case as intended. Then decide which parts should become general capabilities.

## What I want to prove

My first proof is a small team of agents that does useful work every week. I want it to delegate one task without expanding its authority, survive a restart without losing the work, and bring back evidence a person can check promptly. I want that person to improve a procedure once and see the improvement take effect on the next run. Then I want another Jido builder to repeat the experiment on a different kind of work.

I will know this is working when people can give their agents more responsibility with good reason. They can see what the team delivered, where it needed help, and how it changed after feedback. That is the organization I want to build.
