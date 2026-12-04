import type { ImageGenerator } from "./types";
import { createGeminiImageGenerator } from "./providers/gemini";

// The only implemented image generator. `imagen` was removed on 2026-12-04: Google no longer
// serves ANY imagen-* model on the Generative Language endpoint @google/genai talks to (a
// v1beta/models list returns 67 models, none of them imagen), so the provider could not
// succeed and had never produced an image on any deployment. Adding a provider = a case here
// plus a file in ./providers; widen ImageGeneratorName in the same change.
export type ImageGeneratorName = "gemini";

export function getImageGenerator(provider: ImageGeneratorName): ImageGenerator {
  switch (provider) {
    case "gemini":
      return createGeminiImageGenerator();
    default:
      throw new Error(
        `Image generator provider "${provider as string}" is not yet implemented`
      );
  }
}

export type { ImageGenerator, ImageResult } from "./types";
