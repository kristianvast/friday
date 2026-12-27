// Source: ../friday-chat/packages/shared/src/fridayChatTools.ts @ e6fe2fd4a5c14c3fc3725e2619ee7da86ce0b28e

export const FRIDAY_IMAGE_MODEL = "gemini-nano-banana-3";

export const FRIDAY_FORMATS_PROMPT =
  'When it helps the answer, you may use a diagram in a ```mermaid block, math as $$...$$ or \\( ... \\), or a chart as a ```chart block holding JSON like {"type":"bar|line|pie","title":"...","x":["..."],"series":[{"name":"...","values":[1,2]}]}. You can search the web, and create_image makes a picture.';

export const CREATE_IMAGE_DECLARATION: Record<string, unknown> = {
  name: "create_image",
  description:
    "Create a picture from a description and show it to the user. Use it when the user asks for an image, drawing, photo, logo or illustration.",
  parameters: {
    type: "OBJECT",
    properties: {
      prompt: { type: "STRING", description: "A detailed description of the picture" },
    },
    required: ["prompt"],
  },
};

export const ASK_QUESTION_DECLARATION: Record<string, unknown> = {
  name: "ask_question",
  description:
    "Ask the user 1 to 4 concise structured questions with clickable options (single or multi-select) plus free-text answer. Pauses until the user answers.",
  parameters: {
    type: "OBJECT",
    properties: {
      title: { type: "STRING", description: "Optional short heading shown above the questions" },
      questions: {
        type: "ARRAY",
        description: "1 to 4 structured questions to present to the user",
        items: {
          type: "OBJECT",
          properties: {
            id: { type: "STRING", description: "Stable identifier for this question" },
            header: { type: "STRING", description: "Short tab label (1-2 words)" },
            question: { type: "STRING", description: "The question text" },
            multi_select: { type: "BOOLEAN", description: "Allow selecting multiple options" },
            options: {
              type: "ARRAY",
              items: {
                type: "OBJECT",
                properties: {
                  label: { type: "STRING", description: "Short option label" },
                  description: { type: "STRING", description: "Optional option explanation" },
                },
                required: ["label"],
              },
            },
          },
          required: ["id", "question", "options"],
        },
      },
    },
    required: ["questions"],
  },
};

export const FRIDAY_TOOL_REPLIES = {
  imageFailed: "Image failed",
  noImage: "No image came back. Tell the user and offer to try again.",
  imagesCreated: (count: number) =>
    `Created ${count} image(s); the user sees them under your reply.`,
  noQuestions: "No valid questions were provided.",
  toolFailed: "Tool failed",
} as const;
