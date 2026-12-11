# Scripture text search plan

## Shared entry field

- Add a **Reference / Text search** control above the existing field. Each page load starts in Reference mode. Switching modes keeps the typed text and updates the field label, example, and submit button. On submission, a leading straight or curly double quote selects Text search. Keep Shift+Enter and input method composition behavior.
- **Reference** keeps the current lookup, passage picker, and history behavior. Choosing a passage from History selects Reference mode and opens it.
- **Text search** searches the NASB across the whole Bible by default. Show an **All books** filter with the 66 books, and apply it when submitting. Hide the passage picker in this mode.

## Matching and results

| Input | Matching verses |
| --- | --- |
| `love` | Contains the whole word `love`, regardless of capitalization |
| `faith works` | Contains both whole words in either order |
| `"light shines"` | Contains those adjacent words in that order |
| `"light shines" darkness` | Contains the phrase and the word `darkness` |

Straight and curly double quotes delimit phrases. Punctuation and whitespace separate words. Each match is within one verse. Search accepts up to 300 characters and 32 words. Report empty searches and incomplete quotes in the search feedback.

- Show the total number of verses and up to 25 results per page in Bible order. Each result shows its reference and full verse with matching text highlighted. Provide Previous and Next page controls.
- Selecting a result opens its chapter in the reader and focuses the matched verse beneath the sticky toolbar. Use the reader’s normal original-language display and word details. **Back to results** stays available in the toolbar and restores the submitted query, book, page, and focus on the selected result.
- Search results are kept for the current view. Passage History and the offline passage cache continue to reflect reference lookups.

## API and edition support

- Add `GET /api/search` with `q`, optional `book`, `page`, and `edition` parameters. Default to page 1, all books, and `NASB`. Return the edition, page, page size, total, and matches. Each match contains the book, chapter, verse, displayed text, and UTF-16 highlight ranges. Respond to invalid requests with a short message the reader can display.
- Use the supplied read-only SQLite database and the `verses_fts` index for NASB. Bind the search expression as a parameter and quote user words as literals so SQLite operators cannot change the search. Use SQLite’s highlights on the returned page and render them as text and `<mark>` elements.
- Keep query parsing, paging, and the result format shared. Register an edition-specific search function for the text source and matching behavior. The Hebrew Bible and Greek New Testament can use their verse text. The Septuagint needs verse-level text assembled from its ordered tokens. Decide accent and pointing behavior when adding those editions. All providers return canonical coordinates so they can reuse the same navigation.

## Verification

- Verify lookup, picker, History, and original-language word details still work through their existing entry points.
- Check whole words, multiple words, phrases, mixed queries, capitalization, punctuation, the book filter, and page boundaries against the supplied database. Check empty results, invalid input, and endpoint errors.
- On desktop and at a narrow viewport, submit with Enter, open a matching verse, and return to the same result and page. Check visible keyboard focus, the sticky toolbar, and continued access to original-language text in the chapter reader.
