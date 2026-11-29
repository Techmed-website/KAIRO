import DOMPurify from 'dompurify';
import { Fragment, useMemo } from 'react';

const URL_RE = /((?:https?:\/\/)?(?:[a-z0-9-]+\.)+(?:com|ng|me|org|net|app|io)(?:\/[^\s<>"')]*)?|\b0[789][01]\d{8}\b)/gi;

function href(t: string): string {
  if (/^0[789][01]\d{8}$/.test(t)) return `https://wa.me/234${t.slice(1)}`;   // a WhatsApp number
  return /^https?:\/\//i.test(t) ? t : `https://${t}`;
}

/** Plain text with line breaks; links and WhatsApp numbers become tappable. */
export function Linkified({ text }: { text: string }) {
  const lines = text.split('\n');
  return (
    <>
      {lines.map((line, i) => (
        <Fragment key={i}>
          {line.split(URL_RE).map((part, j) => j % 2 === 1
            ? <a key={j} href={href(part.replace(/[.,!?]+$/, ''))} target="_blank" rel="noopener noreferrer">{part}</a>
            : <Fragment key={j}>{part}</Fragment>)}
          {i < lines.length - 1 && <br />}
        </Fragment>
      ))}
    </>
  );
}

/**
 * Event copy written by TECHMED (description, instructions, result messages). Plain text is linkified; text with tags is
 * sanitized with a small allowlist (formatting + https/wa.me links only).
 */
export function EventText({ value, className, as: Tag = 'div' }: { value?: string | null; className?: string; as?: 'div' | 'p' | 'span' }) {
  const html = useMemo(() => {
    if (!value || !/<[a-z][\s\S]*>/i.test(value)) return null;
    const clean = DOMPurify.sanitize(value, {
      ALLOWED_TAGS: ['b', 'strong', 'i', 'em', 'u', 'br', 'p', 'span', 'small', 'ul', 'ol', 'li', 'a', 'h3', 'h4'],
      ALLOWED_ATTR: ['href'], ALLOWED_URI_REGEXP: /^(?:https:|tel:|mailto:)/i,
    });
    return clean.replace(/<a /g, '<a target="_blank" rel="noopener noreferrer" ');
  }, [value]);
  if (!value) return null;
  if (html !== null) return <Tag className={className} dangerouslySetInnerHTML={{ __html: html }} />;
  return <Tag className={className}><Linkified text={value} /></Tag>;
}
