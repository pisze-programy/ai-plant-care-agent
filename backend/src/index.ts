import { saviaAIService } from "./ai/index";
import { createWorker } from "./app";

export default createWorker(saviaAIService);
