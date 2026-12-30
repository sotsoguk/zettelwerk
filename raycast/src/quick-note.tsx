import { Action, ActionPanel, Form, open, popToRoot, showToast, Toast } from "@raycast/api";

interface FormValues {
  title: string;
  body: string;
}

export default function QuickNoteCommand() {
  async function handleSubmit(values: FormValues) {
    const params = new URLSearchParams();
    if (values.title.trim()) params.set("title", values.title.trim());
    if (values.body.trim()) params.set("body", values.body.trim());

    const deepLink = `zettelwerk://new?${params.toString()}`;
    await open(deepLink);
    await showToast({ style: Toast.Style.Success, title: "In Zettelwerk geöffnet" });
    await popToRoot();
  }

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Notiz anlegen" onSubmit={handleSubmit} />
        </ActionPanel>
      }
    >
      <Form.TextField id="title" title="Titel" placeholder="z. B. Einkaufsliste" autoFocus />
      <Form.TextArea id="body" title="Inhalt" placeholder="Notiz eingeben..." />
    </Form>
  );
}
