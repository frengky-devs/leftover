# Why rules decide, not a model

Leftover started with a question: does deciding what is safe to delete need AI? An early prototype compared a few
approaches.

The test used a small hand-labelled set (about 50 folders) from one machine. The table corrections were tuned on the
same set, so the last figure is optimistic. **These figures are for the prototype, not for the shipped rules.** The
shipped rules are stricter.

| Approach | Matches the hand labels |
|---|---|
| Rules alone | 80.8% |
| Boosted-tree classifier (Create ML), trained on rule labels | 55.8% |
| Same, hand labels weighted ×30 | 61.5% |
| Apple's on-device model (Foundation Models) deciding | 25.0% |
| **Rules + known-apps table + recent-activity check** | **94.2%** |

## Trained classifier

With so few hand labels, it mostly learned to copy the rules, and did worse than the rules on the hand labels.
A useful model needs many more real decisions, from many computers. Leftover logs your choices on your Mac only
(`decisions.jsonl`) and sends them nowhere.

## On-device language model

- **Deciding:** working from metadata alone, it marked almost everything safe, including things that must be kept.
- **Explaining a decision the rules made:** it was slow, and it made up app names.

So rules and the known-apps table decide. Each suggestion can be traced to a measured fact or a table entry.
Apple Intelligence only rewords an explanation that already exists, and only if you turn it on.
