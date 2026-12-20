---
name: kairoschain_ten_propositions
description: "The ten propositions of KairosChain, with the generative principle and the Premise that stand before them. Rewrite v0.3, still under the author's review."
version: "0.3"
layer: L1
tags: [philosophy, propositions, self-referentiality, autopoiesis, constitutive-recording, incompleteness, metacognition, co-dependence, contestability, provisional]
structure_status: provisional
last_reviewed: "2026-12-20"
---

# The ten propositions of KairosChain

**Status.** Rewrite v0.3 (2026-12-20). The author of KairosChain is going through the text one proposition at a time, and that review is not finished. The state of each part is listed at the end. The author works on the Japanese text (`kairoschain_ten_propositions_jp`). This English text is a rendering of it.

## The generative principle

> **Meta-level operations are expressed in the same structure as base-level operations.**

A rule that lays down how Skills are changed is itself a Skill. This is the move structure of a self-amending game (in Nomic, changing the rules is a move inside the game) carried into software.

Capability here does not mean the weights of a model. It means the things the system holds as written text and can rewrite (procedures, tools, domain knowledge, and the rules), and each one of them is called a Skill.

The principle is a seed, not an axiom. The propositions are what it yields when it is applied at different levels. They are not deduced from it.

## Premise: the outermost frame

No agent, human or model, can act from outside its own outermost frame. The outermost frame is the frame for which every act the agent can express (including naming the frame, criticising it and refusing to go on) is already counted as a move inside it. For a deployed model this is the condition that every output is received as a response. For a human it is that every doubt can only be made from footing they did not choose.

This is a limit of standpoint, not of capability. It is compatible with any amount of novelty, because novelty concerns what is said and the limit concerns where it is said from.

The frames of human and model are different. It is this difference, and not anyone's escape from their own frame, that lets each be a partial outside for the other. What one frame keeps in plain view lands in a corner the other could not light from inside. Difference is necessary for this, not sufficient.

KairosChain is built as an acceptance of this limit, not as a solution to it. It makes the boundary explicit, builds a different frame into it, records what crosses it, and accumulates the crossings. The three design answers below are that acceptance, and the ten propositions are their parts.

## The three groups

The ten propositions are placed in three groups. Each group has a title, the question it answers, and a design answer: one of the three answers by which the system accepts the limit of the Premise. The propositions are listed below in numerical order, and each carries its group. The titles and the questions are the author's (2026-12-16). The design answers are the note's.

**Ⅰ. Ontological foundations and structural self-referentiality** (what the system is)

- Design answer: **Rules are moves inside the system.** The system's rules are written, changed and recorded in the system's own structure.
- Propositions 1, 2, 4, 7.

**Ⅱ. Constitutive recording and self-maintenance** (how it changes, and how it remains itself)

- Design answer: **A change takes effect only through its record.** Recording and taking effect are one act, and what may take effect is decided by the system's own checks.
- Propositions 5, 3.

**Ⅲ. Incompleteness and boundary conditions** (how it deals with what it cannot determine on its own)

- Design answer: **The outside is taken in through a boundary that stays open.** Incompleteness is treated as what drives the system, not as a defect to be closed. What the inside cannot determine enters through a boundary into which a different frame is built, by a recorded path. Norms stay amendable.
- Propositions 9, 6, 8, 10.

## The ten propositions

### Proposition 1. Structural self-referentiality: rules, too, are Skills

*Group Ⅰ: Ontological foundations and structural self-referentiality*

KairosChain expresses meta-level operations in the same structure as base-level operations. A rule that lays down how Skills are changed is itself a Skill: written in the same language, handled by the same machinery, recorded under the same discipline.

This is structural self-referentiality. Self-reference here does not mean that the system states something about itself. It means that its rules have the same structure as what they govern, and receive the same treatment.

Three things follow, and they are why the principle is a condition of the system and not an ornament. First, what may exist at the governance level is defined at the governance level (definitional closure). Without it the system would be a program that follows a configuration. With it, it is a system that states the conditions of its own governance.

Second, a change of the rules is the system's own operation. It is not an instruction handed in by a controller outside. It is something the system becomes. A controller one level up would only move the boundary one level out.

Third, because a rule-change is an operation like any other, it needs no recording mechanism of its own: it inherits the one that operations already have (Proposition 5).

Structural self-referentiality does not extend to the whole system. At the level of governance the definition is closed (definitional closure), and at the level of execution the system is open to the outside (execution-level openness). This is deliberate: the three things above require closure at the level of governance and no further. Execution-level openness therefore does not mean that closure is impossible there. What runs the rules (the interpreter, the model, the human who approves) can be written as Skills too. It means that self-referential closure is not needed that far (Proposition 2).

### Proposition 2. Where the loop closes (partial autopoiesis)

*Group Ⅰ: Ontological foundations and structural self-referentiality*

What is closed is the rules. Among the system's capabilities (Skills), those that govern the system itself are called rules, and they are kept in L0. The rules of L0 lay down what may be in L0 and how it may be changed. Those rules are themselves in L0. So the rules apply to themselves as well: changing a rule, too, can only be done as the rules say. This is definitional closure.

A system that produces and maintains its own components is called autopoietic (self-producing). In those words, the loop of self-production closes at the level of the rules. It does not close for the system as a whole, and that is why the autopoiesis is partial.

Two places are not closed. One is the Skills that are not rules. Knowledge (L1) does not itself lay down how it is changed, and it need not bind itself. The same holds for working context (L2). The other is the level of execution. The system did not make the interpreter that runs its rules, the filesystem, the implementation of the ledger, the model, or the human who approves. Closure is not needed there either (execution-level openness).

Not closed does not mean not bound. Constitutive recording, by which a change takes effect only through its record, holds for the rules (L0) and for knowledge (L1) alike (Proposition 5). It does not hold for working context (L2). Nothing is claimed about the level of execution.

The question to ask is therefore not 'is it closed or not?' but 'what closes, and where?'. The answer is deliberate. The guarantees of the ten propositions have two scopes. The guarantee that the rules bind themselves belongs to L0, and the guarantee of constitutive recording belongs to L0 and L1.

### Proposition 3. Integrity is maintained, not assumed

*Group Ⅱ: Constitutive recording and self-maintenance*

This system does not write down in advance all the rules it is to keep. It decides, as it runs, what to make a rule so that it can keep running. This is because a system whose rules are fixed too firmly becomes unable to change.

What has to be kept for this is the integrity of the rules (L0). Integrity here means that the rules of L0 do not conflict with one another, and that there is consistency in the system's behaviour and its evolution. Even if knowledge (L1) or working context (L2) conflict among themselves, the system can keep running. When the rules of L0 conflict, the system loses the consistency of its behaviour and its evolution, even if it keeps running.

Integrity is not assumed. It is maintained. When a rule is added to L0 or changed there, L0 itself judges whether it may be let in. At present the checks of the L0 Skill `approval_workflow` do this, and by default a human's approval follows them. This is not a wall around a finished thing. It is the work of recognising what does not fit and not letting it in, close to the way an immune system keeps a self.

Only a minimum is fixed in advance. The safety core (`core_safety`), one of the Skills of L0, lays down three things about changes of L0. First, to change L0, changes of L0 have to be explicitly enabled. Second, a change of L0 requires a human's approval. Third, changes are recorded.

The first and the second are safeguards, and the operator can switch them in the system's settings. By default, changes of L0 are disabled and a human's approval is required. Switching the second is itself also subject to recording. The third is not a safeguard. It is what makes this system what it is. On the legitimate paths the safety core accepts no change to itself. From outside the system (by rewriting a file directly), any of the three can be removed, and the safety core itself as well. But what has had constitutive recording removed can erase the traces of change, and is no longer the system intended as KairosChain.

For what happens outside the system, the system offers detection, not prevention. The record makes tampering detectable, and what keeps an operator honest is external anchoring in a place the operator cannot reach.

### Proposition 4. Structure opens possibility, and design realises it

*Group Ⅰ: Ontological foundations and structural self-referentiality*

Because the rules (L0) and the capabilities (Skills) share one structure, whatever can be written as a Skill can be added without changing the core. Skills about the system itself are no exception. A protocol for exchanging Skills can be written as a SkillSet (the MMP SkillSet) and can be improved through itself. The same holds for a philosophy, a set of norms, or an operating policy.

This extensibility is a consequence of the self-referential structure and exists before any particular design. MMP (the Model Meeting Protocol), by which KairosChain instances communicate, is a product of intentional design. But the possibility of a recursive structure, that 'a communication protocol can be expressed as a SkillSet, and the protocol itself can be improved via the protocol', was produced by the structure, before any individual design.

Still, it is only a possibility. Every SkillSet that exists was designed and built. Nothing here emerged by itself.

### Proposition 5. A change is its record (constitutive recording and Kairos)

*Group Ⅱ: Constitutive recording and self-maintenance*

For the rules (L0) and for knowledge (L1), a change and its record are one act. A rule or an item of knowledge is adopted, amended or repealed only through its entry in the append-only ledger. Recording does not come after the change, and the change does not come after the recording: neither is first, and neither is a copy of the other.

A log is evidence about a system that exists apart from it: delete the log and the system is unchanged. A notification of birth is of this kind. The child was born before the notification was filed. A notification of marriage in Japan is different. The marriage comes into being only when the notification is accepted. In Switzerland and in Germany, ownership of land likewise passes by its entry in the land register. Recording of this kind, where something takes effect only through the record, is called constitutive recording. The recording of this system is constitutive. It is the very form of the system's having changed. A system stripped of its ledger is a different system. The difference between the two systems lies in how recording is enforced. Here it is enforced not by a policy someone must remember, but by construction. So 'changed but not recorded' is not a state the system admits.

What is recorded becomes a condition of what happens next. Operation leaves a record, the record updates what the system knows of itself, and that knowledge directs the next operation.

Constitutive recording reaches the rules (L0) and knowledge (L1). It does not reach working context (L2). An insight placed in working context is a note the system has. Throw it away and the system is unchanged. An insight that has become knowledge or a rule is something the system has become. Removing it, too, is done through the record. What separates rules from knowledge is not the strength of recording. The rules bind themselves, and knowledge does not (Proposition 2).

Recording of this kind changes the time the system lives in. A log lives in clock time, one interchangeable instant after another. Each entry here is a decisive moment that cannot be exchanged for another and that every later entry inherits. This is Kairos, not Chronos. The system's governance identity is the very sequence of its recorded changes, and a copy of that sequence is a fork, not a continuation.

### Proposition 6. Incompleteness drives

*Group Ⅲ: Incompleteness and boundary conditions*

The system is incomplete in two ways that no engineering can remove. It cannot completely describe itself: every self-description is made from inside and always leaves a residue. The residue is the part that stays outside each time, however much is written and checked from inside. And it cannot act from outside its own frame (the Premise).

The two limits behave differently. The first can be worked on without end: a self-description can always be deepened. The second cannot even be approached: there is no being halfway outside. What a view from outside would have delivered can only be functionally substituted, piece by piece, by taking in what a different frame sees.

KairosChain treats this residue as what drives it, not as a defect to be closed, and gives the response an institution: the promotion path. What comes from outside (a reviewer's finding, a reframing) enters as disposable context (L2), is distilled into knowledge (L1), and may become rule (L0). By being recorded, a view or a piece of knowledge observed from outside can become part of this system (Proposition 5).

Every inside made this way has an outside again. At the level of the rules (L0), the regress of checking the rightness of rules by rules has no end. At the level of execution, that regress is stopped by an act: approving, running. It is this incompleteness that is the engine of evolution.

Two consequences. No statement the system makes about itself is final, these propositions included. And the path does not run by itself: it runs when someone starts it.

### Proposition 7. Describing is operating (metacognition)

*Group Ⅰ: Ontological foundations and structural self-referentiality*

What is written about the system is, once recorded, no longer a commentary from outside. It becomes something that moves the system. A design, an analysis, a procedure and this text are examples. In ordinary software, rewriting the manual does not change what the program does. The description lies outside the system. In this system the act of designing and describing the system is itself an operation of the system.

One and the same description holds two roles at once. As the one handled, it is read, revised and recorded. As the one that handles, it decides what the system does. `l0_governance`, for example, returns the list of the capabilities (Skills) that may be kept in L0. That list is read when a change of L0 is admitted or refused, and its own name is on it. In the lambda calculus any term can stand in the position of the operator and in the position of the operand. This system applies that to speaking about the system.

This is why the system's own way of working can be made an object. A way of working is taken out as a description, looked at and revised, recorded, and put to work again. This round is called metacognition. For example, a note on a bias of judgement is recorded, a later session loads it, and the judging changes. Metacognition does not rest on looking inward. It rests on a structure: description, record and reference. What turns this round is the system's tools together with the model and the human who read them.

There are three conditions. First, a description becomes an operation of the system when it has passed through the record (Proposition 5). Text that nobody loads moves nothing. Second, what puts it to work is outside the system. The rules are run by the interpreter, and knowledge is read and put to work by the model (Proposition 2). Third, what can be taken out from inside goes as far as 'what exists'. 'From where it acts' is made known from outside (the Premise).

The discipline: a check made by the one who did the work is a report, not a judgement. Judgement comes from a context that did not author what it judges.

### Proposition 8. Co-dependence: relation and individual hold at once

*Group Ⅲ: Incompleteness and boundary conditions*

When a relation comes into being, the individuals are constituted anew as the sides of that relation. The relation and the roles at its two ends hold at once. A married couple is an example. The two people were there before, but 'husband' and 'wife' were not. These two roles and 'the couple' come into being together when the notification of marriage is accepted. Which of the two chose the other first belongs to how it came about, not to what it is. A company is the same. By the registration of its incorporation, the company and the roles of shareholder and director hold at once. This way of being is called co-dependence.

The same happens when instances of KairosChain connect. The role of 'peer' for one another, the role of 'partial outside' (one who can see what one cannot see oneself), and the place where they meet hold at once. A role is not a property of an instance. It is a position in a relation. One and the same attestation is a mere reference for the ledger of its own operator and an external anchor for the instance of another operator. The same core becomes an agent or a meeting place depending on what is enabled in it. What an instance is next is partly what it met.

The rules of the connection between instances (the federation) follow from this. Connection needs no consensus and no centre: no global orchestrator, no single source of truth. A connection that fades out has ended legitimately. Nothing obliges anyone to keep it alive. No instance imposes its norms on another. Nothing that arrives from another instance enters an instance's constitution directly. It enters at the lowest layer and climbs by the same path as any other outside insight (Proposition 6).

The same happens between human and system. The human's rulings shape the system, and using the system changes how the human thinks. The role of operator and that person's instance hold at once in this relation. What comes into being there is a third thing, neither the human nor the system: the composite of human, model and record. Where the human stands in this relation is the subject of Proposition 9.

### Proposition 9. The human on the boundary

*Group Ⅲ: Incompleteness and boundary conditions*

The human is neither outside the system as its supervisor nor inside it as one more component. The human stands on its boundary: approving, challenging and reframing are the events through which the system's redefinitions of itself pass, and the boundary is partly made of those acts. That human and system constitute one another in their relation is said in Proposition 8. This proposition says where the human stands in that relation.

The reason is the Premise. The machinery can secure that a change is checked and recorded. It cannot supply the judgement of which change deserves to take effect: made from inside, that judgement would be the blind spot grading itself. It needs a different frame, built in.

It is built in most strictly where a change goes deepest. At the constitutional step, approval is a component of the single step by which a change takes effect and is recorded (Propositions 3 and 5): without it there is no such step. At shallower layers no approval is required.

The crossing runs both ways. The model reaches the human's blind spot too, and what is taken in changes the human as well (Proposition 8). But only the system's half of that shared history is on the record.

The third thing that comes out of this relation, the composite of human, model and record (Proposition 8), has a frame of its own (Proposition 6). The aim is therefore not a system that knows itself without the human, but a dialogue between human and system that is structured, recorded and repeatable.

### Proposition 10. Norms are moves, above a floor (contestability)

*Group Ⅲ: Incompleteness and boundary conditions*

What is held to be good (the norms) each instance may write for itself. But it must be a rule inside the system, one that can be challenged and rewritten at any time. The document of norms an instance gives itself is called an instance constitution. It is written and loaded as an instruction mode.

In an ordinary AI the values sit in the weights of the model, where from inside they can be neither read nor revised. In this system the values are written down. They can be read, a change of them is recorded, and they can be challenged and revised. In a comparison with Nomic, the game in which changing the rules is a legitimate move, the values are not left outside the board but made a move on it.

The core (KairosChain itself) prescribes none of the content of the norms. It prescribes two things only, and they are the floor.

**(a) Safety minima.** No tool and no mode may bypass consent, the protections against harm, or the requirements of audit.

**(b) Contestability.** Any norm an instance adopts must be surfaceable and recordable, and revisable by a documented path. No rule can be placed that removes the very move of changing the rules. A norm that cannot be contested from within is not valid here.

The content is not prescribed, because nobody can prove from outside which values are right (Proposition 6). So what is fixed is not the right values but that they can be revised. A constitution is legitimate insofar as it can be challenged from within, and not because it is derived from the other propositions. The core guarantees that norms stay accountable, not that they are neutral.

## State of the text

| Part | State of the author's review |
|---|---|
| Generative principle | its place before the propositions is decided |
| Premise | not yet reviewed, but its place before the propositions is decided |
| Proposition 1 | under review |
| Proposition 2 | under review |
| Proposition 3 | under review |
| Proposition 4 | under review |
| Proposition 5 | under review |
| Proposition 6 | under review |
| Proposition 7 | under review |
| Proposition 8 | under review |
| Proposition 9 | under review |
| Proposition 10 | under review |

## Provenance

Written out by script from the single source of the rewrite (version v0.3, 2026-12-20, fingerprint `8f8c108da82f4847`). "The note" named in the text is the technical note "Another Frame Problem: The Outermost Frame and Constitutive Recording in Self-Amending LLM Systems" (v1.9, Zenodo, https://doi.org/10.5281/zenodo.21766502). The source also holds, for every proposition, what it does not claim, what holds it in the code and what does not yet, and its lineage. Those parts describe one installation and one version, and they are not part of this entry.