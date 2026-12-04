# Translation review: web links dialog (2026-12-04)

The four new messages of the dialog that asks before opening a web link a member wrote in a post
description or a comment (`linkOpenTitle`, `linkOpenBody`, `linkOpenAction`, `linkOpenCopy`). One
fresh reviewer per language, given the English, the translation, where each message appears,
`BRIEF.md` and the glossary; never the translator's reasoning. Spanish, Portuguese, German and
Japanese: no findings.

| lang | key | severity | problem | current | proposed | outcome |
|---|---|---|---|---|---|---|
| ru | linkOpenBody | low | The site name ends the sentence, so the closing period lands right after the domain and can be read as part of the address; «сайт» also gives the bare Latin name a Russian noun to lean on. | Вы покинете Makapix Club, и в браузере откроется {host}. | Вы покинете Makapix Club, а сайт {host} откроется в браузере. | applied |
| zh | linkOpenTitle | low | The only confirmation title written as "要…吗？" with 此; every other one is a bare verb phrase plus "？" and uses 这个 / 这条 (删除这个帖子？, 打开“{name}”？). | 要打开此链接吗？ | 打开这个链接？ | applied |
| fr | linkOpenCopy | low | Fit only: with "Annuler" and "Ouvrir" the three buttons may not fit one row on a narrow phone. | Copier le lien | Copier | kept |
| ru | linkOpenCopy | low | Fit only, same as French. | Копировать ссылку | Копировать | kept |

## Systemic notes

- **The button row may stack, and that is accepted.** The fr and ru reviewers proposed the bare
  "Copy" word to save width, and the de, es and ja reviewers flagged the same row as wide without
  proposing a change. All of them estimated; none measured. The dialog's actions stack vertically
  when they do not fit, nothing clips (`test/link_text_test.dart` opens the dialog at 320 px wide
  in every language), and "Copy link" says what is copied in the same words as the toast that
  follows it (`linkCopiedShort`). The wording stays the same in all eight languages.
- **The period after the site name** (the ru finding) exists in the other languages whose
  sentence ends on `{host}` too (zh). The full address sits in its own box right below, so the
  sentence is not where anyone reads the address from; ru was changed because the reviewer's
  wording also reads better, not to remove the period everywhere.
