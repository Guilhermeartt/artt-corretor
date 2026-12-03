// Browser-only integration fixture. Bundle with the official npm packages:
// lexical@0.52.0, @lexical/history@0.52.0, esbuild@0.25.12.
import {
  $createParagraphNode, $createTextNode, $getRoot,
  createEditor, UNDO_COMMAND
} from 'lexical';
import {createEmptyHistoryState, registerHistory} from '@lexical/history';

const rootElement = document.querySelector('#lexical');
const editor = createEditor({namespace:'artt-lexical-fixture',onError:error=>{throw error;}});
editor.setRootElement(rootElement);
editor.setEditable(true);
registerHistory(editor,createEmptyHistoryState(),300);

let renderCount = 0;
editor.registerUpdateListener(() => { renderCount++; });

const setParagraphs = paragraphs => editor.update(() => {
  const root = $getRoot();
  root.clear();
  for (const value of paragraphs) {
    const paragraph = $createParagraphNode();
    paragraph.append($createTextNode(value));
    root.append(paragraph);
  }
});

window.lexicalFixture = {
  editor,
  setParagraphs,
  paragraphs() {
    let values;
    editor.getEditorState().read(() => {
      values = $getRoot().getChildren().map(node => node.getTextContent());
    });
    return values;
  },
  renderCount: () => renderCount,
  formatFirstText: () => editor.update(() => {
    $getRoot().getFirstChild().getFirstChild().toggleFormat('bold');
  }),
  undo: () => editor.dispatchCommand(UNDO_COMMAND, undefined)
};
setParagraphs(['👋 Voçe chegou.', 'Outro parágrafo.']);
