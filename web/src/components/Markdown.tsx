import { Fragment, type ReactNode } from "react";
import { Link } from "react-router-dom";

/** Small markdown subset agents actually emit: paragraphs, lists, headings, pipe tables, **bold**, `code`. */
export default function Markdown({ text, symbols }: { text: string; symbols: Set<string> }) {
  const blocks: ReactNode[] = [];
  const lines = text.replace(/\r/g, "").split("\n");
  let i = 0;
  while (i < lines.length) {
    const l = lines[i];
    if (!l.trim()) { i++; continue; }
    if (l.trim().startsWith("```")) {
      const body: string[] = [];
      for (i++; i < lines.length && !lines[i].trim().startsWith("```"); i++) body.push(lines[i]);
      i++;
      blocks.push(<pre className="log" key={i}>{body.join("\n")}</pre>);
    } else if (/^\s*\|.*\|\s*$/.test(l)) {
      const rows: string[][] = [];
      for (; i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i]); i++) {
        if (/^\s*\|[\s:|-]+\|\s*$/.test(lines[i])) continue;
        rows.push(lines[i].trim().slice(1, -1).split("|").map((c) => c.trim()));
      }
      const [head, ...body] = rows;
      blocks.push(
        <div className="table-wrap" key={i}><table className="data md">
          <thead><tr>{head.map((c, j) => <th key={j} className={j ? "" : "l"}>{inline(c, symbols)}</th>)}</tr></thead>
          <tbody>{body.map((r, k) => <tr key={k}>{r.map((c, j) => <td key={j} className={j ? "" : "l"}>{inline(c, symbols)}</td>)}</tr>)}</tbody>
        </table></div>);
    } else if (/^\s*([-*•]|\d+[.)])\s+/.test(l)) {
      const ordered = /^\s*\d/.test(l);
      const items: string[] = [];
      for (; i < lines.length && /^\s*([-*•]|\d+[.)])\s+/.test(lines[i]); i++) items.push(lines[i].replace(/^\s*([-*•]|\d+[.)])\s+/, ""));
      const L = ordered ? "ol" : "ul";
      blocks.push(<L key={i}>{items.map((t, k) => <li key={k}>{inline(t, symbols)}</li>)}</L>);
    } else if (/^#{1,4}\s/.test(l)) {
      blocks.push(<h4 key={i}>{inline(l.replace(/^#+\s/, ""), symbols)}</h4>);
      i++;
    } else {
      const para: string[] = [];
      for (; i < lines.length && lines[i].trim() && !/^\s*(\||[-*•]\s|\d+[.)]\s|#{1,4}\s|```)/.test(lines[i]); i++) para.push(lines[i]);
      blocks.push(<p key={i}>{inline(para.join(" "), symbols)}</p>);
    }
  }
  return <div className="md">{blocks}</div>;
}

function inline(s: string, symbols: Set<string>): ReactNode {
  return s.split(/(\*\*[^*]+\*\*|`[^`]+`|\b[A-Z]{4,5}\b)/g).map((part, k) => {
    if (part.startsWith("**") && part.endsWith("**")) return <b key={k}>{part.slice(2, -2)}</b>;
    if (part.startsWith("`") && part.endsWith("`")) return <code key={k}>{part.slice(1, -1)}</code>;
    if (symbols.has(part)) return <Link key={k} className="sym-link" to={`/company/${part}`}>{part}</Link>;
    return <Fragment key={k}>{part}</Fragment>;
  });
}
