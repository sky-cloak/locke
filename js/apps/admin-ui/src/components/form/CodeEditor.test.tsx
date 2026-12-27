/**
 * @vitest-environment jsdom
 */
import { cleanup, render } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import CodeEditor from "./CodeEditor";

// The editor highlights its value by building HTML and parsing it again.
describe("CodeEditor", () => {
  afterEach(cleanup);

  it("highlights the value and keeps markup in it as text", () => {
    const value = '{\n  "name": "<b>a &amp; b</b>"\n}';

    const { container } = render(
      <CodeEditor aria-label="code" language="json" value={value} />,
    );

    const code = container.querySelector("pre code")!;
    expect(code.textContent).toBe(value);
    expect(code.querySelector(".token.property")?.textContent).toBe('"name"');
    expect(code.querySelector("b")).toBeNull();
    expect(container.querySelector("textarea")!.value).toBe(value);
  });
});
