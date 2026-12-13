"use client";

import {
  Loader2,
  Mic,
  Pause,
  Play,
  Send,
  Square,
  Trash2,
} from "lucide-react";
import {
  useEffect,
  useRef,
  useState,
} from "react";
import { createClient } from "@/lib/supabase/browser";

const supabase = createClient();

const MIME_CANDIDATES = [
  "audio/webm;codecs=opus",
  "audio/webm",
  "audio/mp4",
  "audio/ogg;codecs=opus",
  "audio/ogg",
  "audio/mpeg",
] as const;

type SupportedMimeType =
  | "audio/webm"
  | "audio/mp4"
  | "audio/ogg"
  | "audio/mpeg";

type VoiceNoteComposerProps = {
  conversationId: string;
  disabled?: boolean;
  onSent?: () => void;
  onError?: (message: string) => void;
};

function normalizeMimeType(
  value: string,
): SupportedMimeType | null {
  const baseType = value
    .split(";")[0]
    ?.trim()
    .toLowerCase();

  switch (baseType) {
    case "audio/webm":
      return "audio/webm";
    case "audio/mp4":
      return "audio/mp4";
    case "audio/ogg":
      return "audio/ogg";
    case "audio/mpeg":
      return "audio/mpeg";
    default:
      return null;
  }
}

function getRecorderMimeType(): {
  recorderMimeType: string;
  uploadMimeType: SupportedMimeType;
} | null {
  if (
    typeof MediaRecorder === "undefined" ||
    typeof MediaRecorder.isTypeSupported !==
      "function"
  ) {
    return null;
  }

  for (const candidate of MIME_CANDIDATES) {
    if (
      !MediaRecorder.isTypeSupported(candidate)
    ) {
      continue;
    }

    const normalized =
      normalizeMimeType(candidate);

    if (!normalized) {
      continue;
    }

    return {
      recorderMimeType: candidate,
      uploadMimeType: normalized,
    };
  }

  return null;
}

function getAudioExtension(
  mimeType: SupportedMimeType,
) {
  switch (mimeType) {
    case "audio/webm":
      return "webm";
    case "audio/mp4":
      return "mp4";
    case "audio/ogg":
      return "ogg";
    case "audio/mpeg":
      return "mp3";
  }
}

function formatDuration(
  milliseconds: number,
) {
  const totalSeconds = Math.max(
    0,
    Math.floor(milliseconds / 1000),
  );

  const minutes = Math.floor(
    totalSeconds / 60,
  );
  const seconds = totalSeconds % 60;

  return `${minutes}:${seconds
    .toString()
    .padStart(2, "0")}`;
}

export default function VoiceNoteComposer({
  conversationId,
  disabled = false,
  onSent,
  onError,
}: VoiceNoteComposerProps) {
  const [isRecording, setIsRecording] =
    useState(false);
  const [isPaused, setIsPaused] =
    useState(false);
  const [isProcessing, setIsProcessing] =
    useState(false);
  const [elapsedMs, setElapsedMs] =
    useState(0);
  const [reviewBlob, setReviewBlob] =
    useState<Blob | null>(null);
  const [reviewMime, setReviewMime] =
    useState<SupportedMimeType | null>(null);
  const [previewUrl, setPreviewUrl] =
    useState<string | null>(null);

  const recorderRef =
    useRef<MediaRecorder | null>(null);
  const streamRef =
    useRef<MediaStream | null>(null);
  const chunksRef = useRef<Blob[]>([]);
  const startedAtRef =
    useRef<number | null>(null);
  const accumulatedDurationRef =
    useRef(0);
  const cancelledRef =
    useRef(false);
  const conversationIdRef =
    useRef(conversationId);

  useEffect(() => {
    conversationIdRef.current =
      conversationId;
  }, [conversationId]);

  useEffect(() => {
    if (!isRecording || isPaused) {
      return;
    }

    const interval = window.setInterval(() => {
      const startedAt =
        startedAtRef.current;

      if (startedAt === null) {
        return;
      }

      setElapsedMs(
        accumulatedDurationRef.current +
          (Date.now() - startedAt),
      );
    }, 250);

    return () =>
      window.clearInterval(interval);
  }, [isRecording, isPaused]);

  useEffect(() => {
    if (!previewUrl) {
      return;
    }

    return () => {
      URL.revokeObjectURL(previewUrl);
    };
  }, [previewUrl]);

  useEffect(() => {
    return () => {
      cancelledRef.current = true;

      const recorder =
        recorderRef.current;

      if (
        recorder &&
        recorder.state !== "inactive"
      ) {
        recorder.stop();
      }

      streamRef.current
        ?.getTracks()
        .forEach((track) => track.stop());

      recorderRef.current = null;
      streamRef.current = null;
    };
  }, []);

  function reportError(message: string) {
    onError?.(message);
  }

  function stopStream() {
    streamRef.current
      ?.getTracks()
      .forEach((track) => track.stop());

    streamRef.current = null;
  }

  async function cleanupPreparedMessage(
    messageId: string,
  ) {
    try {
      await fetch(
        `/api/conversations/${encodeURIComponent(
          conversationIdRef.current,
        )}/voice?messageId=${encodeURIComponent(
          messageId,
        )}`,
        {
          method: "DELETE",
        },
      );
    } catch {
      // Cleanup is best-effort.
      // The server remains authoritative.
    }
  }

  async function uploadVoiceMessage(
    blob: Blob,
    mimeType: SupportedMimeType,
    durationMs: number,
  ): Promise<boolean> {
    setIsProcessing(true);

    let preparedMessageId: string | null =
      null;

    try {
      const extension =
        getAudioExtension(mimeType);
      const fileName = `voice-${Date.now()}.${extension}`;

      const prepareResponse =
        await fetch(
          `/api/conversations/${encodeURIComponent(
            conversationIdRef.current,
          )}/voice`,
          {
            method: "POST",
            headers: {
              "Content-Type":
                "application/json",
            },
            body: JSON.stringify({
              action: "prepare",
              mime_type: mimeType,
              file_name: fileName,
            }),
          },
        );

      const prepareData =
        await prepareResponse.json();

      if (prepareResponse.status === 401) {
        reportError(
          "Your session has expired. Please sign in again.",
        );
        return false;
      }

      if (!prepareResponse.ok) {
        reportError(
          prepareData.error ??
            "Unable to prepare the voice message.",
        );
        return false;
      }

      const messageId =
        prepareData.message?.id as
          | string
          | undefined;
      const storagePath =
        prepareData.storage_path as
          | string
          | undefined;

      if (!messageId || !storagePath) {
        reportError(
          "The voice message could not be prepared correctly.",
        );
        return false;
      }

      preparedMessageId = messageId;

      const { error: uploadError } =
        await supabase.storage
          .from("message-media")
          .upload(
            storagePath,
            blob,
            {
              contentType: mimeType,
              cacheControl: "3600",
              upsert: false,
            },
          );

      if (uploadError) {
        console.error(
          "Agore voice upload failed:",
          uploadError,
        );

        reportError(
          "The voice recording could not be uploaded.",
        );

        await cleanupPreparedMessage(
          messageId,
        );
        return false;
      }

      const finalizeResponse =
        await fetch(
          `/api/conversations/${encodeURIComponent(
            conversationIdRef.current,
          )}/voice`,
          {
            method: "POST",
            headers: {
              "Content-Type":
                "application/json",
            },
            body: JSON.stringify({
              action: "finalize",
              message_id: messageId,
              storage_path: storagePath,
              file_name: fileName,
              mime_type: mimeType,
              size_bytes: blob.size,
              duration_ms: Math.max(
                0,
                Math.round(durationMs),
              ),
            }),
          },
        );

      const finalizeData =
        await finalizeResponse.json();

      if (
        finalizeResponse.status === 401
      ) {
        reportError(
          "Your session has expired. Please sign in again.",
        );
        await cleanupPreparedMessage(
          messageId,
        );
        return false;
      }

      if (!finalizeResponse.ok) {
        reportError(
          finalizeData.error ??
            "Unable to finish the voice message.",
        );

        await cleanupPreparedMessage(
          messageId,
        );
        return false;
      }

      onSent?.();
      return true;
    } catch (error) {
      console.error(
        "Agore voice message processing failed:",
        error,
      );

      reportError(
        "Something went wrong while sending the voice message.",
      );

      if (preparedMessageId) {
        await cleanupPreparedMessage(
          preparedMessageId,
        );
      }

      return false;
    } finally {
      setIsProcessing(false);
    }
  }

  async function startRecording() {
    if (
      disabled ||
      isRecording ||
      isProcessing ||
      !conversationId
    ) {
      return;
    }

    if (
      typeof navigator === "undefined" ||
      !navigator.mediaDevices?.getUserMedia
    ) {
      reportError(
        "Your browser does not support microphone recording.",
      );
      return;
    }

    const recorderType =
      getRecorderMimeType();

    if (!recorderType) {
      reportError(
        "Your browser does not support a compatible voice recording format.",
      );
      return;
    }

    setElapsedMs(0);
    setIsPaused(false);
    setIsProcessing(false);
    setReviewBlob(null);
    setReviewMime(null);
    setPreviewUrl(null);
    accumulatedDurationRef.current = 0;
    cancelledRef.current = false;
    chunksRef.current = [];

    try {
      const stream =
        await navigator.mediaDevices.getUserMedia(
          {
            audio: true,
          },
        );

      if (
        disabled ||
        cancelledRef.current
      ) {
        stream
          .getTracks()
          .forEach((track) =>
            track.stop(),
          );
        return;
      }

      const recorder =
        new MediaRecorder(stream, {
          mimeType:
            recorderType.recorderMimeType,
        });

      streamRef.current = stream;
      recorderRef.current = recorder;

      recorder.ondataavailable = (
        event,
      ) => {
        if (event.data.size > 0) {
          chunksRef.current.push(
            event.data,
          );
        }
      };

      recorder.onerror = () => {
        cancelledRef.current = true;
        chunksRef.current = [];
        startedAtRef.current = null;
        accumulatedDurationRef.current = 0;

        reportError(
          "The browser could not continue the voice recording.",
        );

        setIsRecording(false);
        setIsPaused(false);
        setElapsedMs(0);
        recorderRef.current = null;
        stopStream();
      };

      recorder.onstop = () => {
        const startedAt =
          startedAtRef.current;

        const durationMs =
          accumulatedDurationRef.current +
          (startedAt === null
            ? 0
            : Math.max(
                0,
                Date.now() - startedAt,
              ));

        startedAtRef.current = null;
        accumulatedDurationRef.current =
          durationMs;
        setIsRecording(false);
        setIsPaused(false);
        setElapsedMs(durationMs);

        const chunks =
          chunksRef.current;

        chunksRef.current = [];
        recorderRef.current = null;
        stopStream();

        if (cancelledRef.current) {
          setElapsedMs(0);
          accumulatedDurationRef.current = 0;
          return;
        }

        if (chunks.length === 0) {
          reportError(
            "The voice recording was empty.",
          );
          return;
        }

        const blob = new Blob(chunks, {
          type: recorderType.recorderMimeType,
        });

        if (blob.size <= 0) {
          reportError(
            "The voice recording was empty.",
          );
          return;
        }

        const maxBytes =
          15 * 1024 * 1024;

        if (blob.size > maxBytes) {
          reportError(
            "That recording is larger than the 15 MB message limit.",
          );
          return;
        }

        const maxDurationMs =
          60 * 60 * 1000;

        if (
          durationMs > maxDurationMs
        ) {
          reportError(
            "That recording is longer than the allowed limit.",
          );
          return;
        }

        setReviewBlob(blob);
        setReviewMime(
          recorderType.uploadMimeType,
        );
        setPreviewUrl(
          URL.createObjectURL(blob),
        );
      };

      startedAtRef.current =
        Date.now();

      setIsRecording(true);
      recorder.start();
    } catch (error) {
      console.error(
        "Agore microphone permission failed:",
        error,
      );

      if (
        error instanceof DOMException &&
        error.name === "NotAllowedError"
      ) {
        reportError(
          "Microphone permission was denied.",
        );
      } else if (
        error instanceof DOMException &&
        error.name === "NotFoundError"
      ) {
        reportError(
          "No microphone was found on this device.",
        );
      } else {
        reportError(
          "Unable to start voice recording.",
        );
      }

      setIsRecording(false);
      recorderRef.current = null;
      stopStream();
    }
  }

  function pauseRecording() {
    const recorder = recorderRef.current;

    if (
      !recorder ||
      recorder.state !== "recording"
    ) {
      return;
    }

    const startedAt = startedAtRef.current;

    if (startedAt !== null) {
      accumulatedDurationRef.current +=
        Math.max(0, Date.now() - startedAt);
      startedAtRef.current = null;
    }

    recorder.pause();
    setElapsedMs(
      accumulatedDurationRef.current,
    );
    setIsPaused(true);
  }

  function resumeRecording() {
    const recorder = recorderRef.current;

    if (
      !recorder ||
      recorder.state !== "paused"
    ) {
      return;
    }

    startedAtRef.current = Date.now();
    recorder.resume();
    setIsPaused(false);
  }

  function stopRecording() {
    const recorder = recorderRef.current;

    if (
      !recorder ||
      recorder.state === "inactive"
    ) {
      setIsRecording(false);
      setIsPaused(false);
      stopStream();
      return;
    }

    recorder.stop();
  }

  function cancelRecording() {
    cancelledRef.current = true;

    const recorder = recorderRef.current;

    if (
      recorder &&
      recorder.state !== "inactive"
    ) {
      recorder.stop();
    } else {
      recorderRef.current = null;
      stopStream();
      setIsRecording(false);
      setIsPaused(false);
      setElapsedMs(0);
    }

    chunksRef.current = [];
    startedAtRef.current = null;
    accumulatedDurationRef.current = 0;
    setElapsedMs(0);
  }

  function discardReview() {
    setReviewBlob(null);
    setReviewMime(null);
    setPreviewUrl(null);
    setElapsedMs(0);
    accumulatedDurationRef.current = 0;
  }

  async function sendReview() {
    if (
      !reviewBlob ||
      !reviewMime ||
      disabled ||
      isProcessing
    ) {
      return;
    }

    const sent = await uploadVoiceMessage(
      reviewBlob,
      reviewMime,
      elapsedMs,
    );

    if (sent) {
      discardReview();
    }
  }

  if (isRecording) {
    return (
      <div className="inline-flex h-11 items-center gap-2 rounded-full border border-[var(--danger)]/25 bg-[var(--surface-raised)] px-2 shadow-sm">
        <button
          type="button"
          onClick={cancelRecording}
          className="inline-flex h-8 w-8 items-center justify-center rounded-full text-[var(--danger)] transition hover:bg-[var(--danger-soft)]"
          aria-label="Cancel voice recording"
          title="Cancel"
        >
          <Trash2 size={15} />
        </button>

        <span
          className="min-w-[46px] text-center text-xs font-semibold tabular-nums text-[var(--foreground)]"
          aria-live="polite"
        >
          {formatDuration(elapsedMs)}
        </span>

        <span className="hidden text-xs font-medium text-[var(--muted)] sm:inline">
          {isPaused ? "Paused" : "Recording"}
        </span>

        <button
          type="button"
          onClick={
            isPaused
              ? resumeRecording
              : pauseRecording
          }
          className="inline-flex h-8 w-8 items-center justify-center rounded-full text-[var(--foreground)] transition hover:bg-[var(--surface)]"
          aria-label={
            isPaused
              ? "Resume voice recording"
              : "Pause voice recording"
          }
          title={isPaused ? "Resume" : "Pause"}
        >
          {isPaused ? (
            <Play size={14} fill="currentColor" />
          ) : (
            <Pause size={14} />
          )}
        </button>

        <button
          type="button"
          onClick={stopRecording}
          className="inline-flex h-8 w-8 items-center justify-center rounded-full bg-[var(--danger)] text-white transition hover:opacity-90"
          aria-label="Stop voice recording"
          title="Stop recording"
        >
          <Square
            size={13}
            fill="currentColor"
          />
        </button>
      </div>
    );
  }

  if (isProcessing) {
    return (
      <div
        className="inline-flex h-11 items-center gap-2 rounded-full border border-[var(--border)] bg-[var(--surface-raised)] px-4 text-xs font-semibold text-[var(--muted-strong)]"
        aria-live="polite"
      >
        <Loader2
          size={15}
          className="animate-spin text-[var(--accent)]"
        />
        Sending voice…
      </div>
    );
  }

  if (reviewBlob && previewUrl) {
    return (
      <div className="flex w-full min-w-0 flex-col gap-2 rounded-2xl border border-[var(--border)] bg-[var(--surface-raised)] p-3 shadow-sm">
        <div className="flex items-center justify-between gap-3">
          <span className="text-xs font-semibold text-[var(--foreground)]">
            Voice recording ready
          </span>
          <span className="text-xs tabular-nums text-[var(--muted)]">
            {formatDuration(elapsedMs)}
          </span>
        </div>

        <audio
          controls
          preload="metadata"
          src={previewUrl}
          className="w-full"
        />

        <div className="flex items-center justify-end gap-2">
          <button
            type="button"
            onClick={discardReview}
            disabled={isProcessing}
            className="inline-flex h-9 items-center gap-2 rounded-full border border-[var(--border)] px-3 text-xs font-semibold text-[var(--muted-strong)] transition hover:bg-[var(--surface)] disabled:opacity-50"
          >
            <Trash2 size={14} />
            Discard
          </button>
          <button
            type="button"
            onClick={() => void sendReview()}
            disabled={disabled || isProcessing}
            className="inline-flex h-9 items-center gap-2 rounded-full bg-[var(--accent)] px-4 text-xs font-semibold text-white transition hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-50"
          >
            <Send size={14} />
            Send
          </button>
        </div>
      </div>
    );
  }

  return (
    <button
      type="button"
      onClick={() => void startRecording()}
      disabled={disabled}
      className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-full border border-[var(--border)] bg-[var(--surface-raised)] text-[var(--muted-strong)] transition hover:border-[var(--accent)]/45 hover:bg-[var(--accent-soft)] hover:text-[var(--accent)] disabled:cursor-not-allowed disabled:opacity-50 sm:h-11 sm:w-11"
      aria-label="Record voice message"
      title="Record voice message"
    >
      <Mic size={17} />
    </button>
  );
}
