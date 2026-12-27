# Texts and translations

Every word ClickMic shows comes from a text file, and every language uses the same word list.

| File | What it is |
| --- | --- |
| `Translations/glossary.json` | The word list: one name for each thing, in every language, with its meaning and the names not to use |
| `Translations/style.md` | How to write: short, plain and the same everywhere |
| `Resources/en.lproj/` | The English texts. The comment above each one says where it is used |
| `Resources/<language>.lproj/` | A translation. The comment above each text is the English it was made from |
| `scripts/translations.rb` | Checks all of the above, and packs texts for a translator |

The app finds its languages by looking for these folders, so a new language needs no code.

## Add a language with AI

Use the language's code from Apple, for example `it` for Italian or `pt-BR` for Brazilian Portuguese.

1. Make a package. It holds the rules, the word list and every text with its comment:

   ```bash
   scripts/translations.rb export it > it.json
   ```

2. Give `it.json` to an AI, or to a person, with this request:

   > Fill in every empty "translation" in this file for the language named in it. Do "words" first, and use Apple's own names for the parts of macOS. Then do "texts": follow "rules", read "use" to see where each text appears, and always use your translations from "words". Keep placeholders such as `%1$@` and `%{accessibility}`. Return the same JSON.

3. Put the result into the app and check it:

   ```bash
   scripts/translations.rb import it it.json
   scripts/verify-localizations.sh
   ```

4. Ask for a second look. This lists the texts that may not use the word list:

   ```bash
   scripts/translations.rb review it
   ```

5. Build the app, choose the language on the Settings page and look at every page. Long words can be cut off.
6. Other apps' password and search fields are recognized by their labels. Add the words for them to `Sources/RemoteMic/TextFieldWords.swift`.

## Change or add a text

1. Change it in `Resources/en.lproj/Localizable.strings`. A new text needs a comment in this form:

   ```
   /* Settings page, button. Opens the folder with the log files. */
   "diagnostics.logs.open" = "Open Log Folder";
   ```

   Say where the text is, what kind of text it is, what it does or when it shows, and what each placeholder stands for. Write `[max 14]` when there is little room. Chinese, Japanese and Korean letters count as two.

2. The check now lists the languages that are behind. Steps 1 to 3 above also update a language: the package then holds only the new and changed texts.

## The word list

Use the word from the list for the thing it names, in every text. To rename something, change the list first, then the texts. Words under `avoid` make the check fail.
