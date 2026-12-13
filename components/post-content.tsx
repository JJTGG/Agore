"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { MentionText } from "@/components/post-mentions";

type PostContentProps = {
  content: string;
  className?: string;
};

export default function PostContent({
  content,
  className = "",
}: PostContentProps) {
  const contentRef = useRef<HTMLParagraphElement>(null);
  const [expanded, setExpanded] = useState(false);
  const [isOverflowing, setIsOverflowing] = useState(false);

  const measureOverflow = useCallback(() => {
    const element = contentRef.current;

    if (!element || expanded) {
      return;
    }

    setIsOverflowing(element.scrollHeight > element.clientHeight + 1);
  }, [expanded]);

  useEffect(() => {
    setExpanded(false);
    setIsOverflowing(false);
  }, [content]);

  useEffect(() => {
    const element = contentRef.current;

    if (!element) {
      return;
    }

    measureOverflow();

    if (typeof ResizeObserver === "undefined") {
      window.addEventListener("resize", measureOverflow);
      return () => window.removeEventListener("resize", measureOverflow);
    }

    const observer = new ResizeObserver(measureOverflow);
    observer.observe(element);

    return () => observer.disconnect();
  }, [content, measureOverflow]);

  return (
    <div>
      <p
        ref={contentRef}
        className={`${className} whitespace-pre-wrap break-words ${
          expanded ? "" : "max-h-[10.5rem] overflow-hidden"
        }`}
      >
        <MentionText content={content} />
      </p>

      {isOverflowing ? (
        <button
          type="button"
          onClick={() => setExpanded((current) => !current)}
          aria-expanded={expanded}
          className="mt-2 text-xs font-semibold text-[var(--accent)] transition hover:underline"
        >
          {expanded ? "Show less" : "Read more"}
        </button>
      ) : null}
    </div>
  );
}
