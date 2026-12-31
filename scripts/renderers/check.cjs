const { webkit, chromium } = require("playwright-core"),
  assert = require("node:assert");
(async () => {
  for (const engine of [chromium, webkit]) {
    console.log(engine.name());
    const b = await engine.launch({
      executablePath:
        engine === chromium
          ? process.env.CHROMIUM_PATH
          : webkit.executablePath(),
    });
    try {
      const p = await b.newPage({ viewport: { width: 390, height: 800 } });
      let requests = [];
      p.on("request", (r) => {
        if (r.url().startsWith("http")) requests.push(r.url());
      });
      p.on("pageerror", (e) => console.log("err", e.message.slice(0, 125)));
      for (const n of [
        "formula",
        "html",
        "svg",
        "css",
        "js",
        "tsx",
        "ts",
        "mermaid",
        "vegaLite",
      ]) {
        try {
          await p.setContent(
            require("fs").readFileSync(
              process.argv[2] + "/" + n + ".html",
              "utf8",
            ),
          );
          if (n == "formula") {
            for (let [source, count] of [
              ["文本 **粗体** $x^2$ 和 \\(y+1\\)", 2],
              ["$$\\int_0^1x^2 dx$$", 1],
              ["\\[\\begin{pmatrix}1&2\\\\3&4\\end{pmatrix}\\]", 1],
              ["`$x$` 价格 $5 和 $10", 0],
              ["$$x+", 0],
              ["\\[x_1 + \\frac{", 0],
              ["$\\notACmd{1}$", 0],
              ["<script>test</script> $x$", 1],
            ]) {
              await p.evaluate((s) => window.typeset(s, 16, 24, 400), source);
              const got = await p.locator(".katex").count();
              console.log(n, source, got);
              assert.equal(got, count);
              if (source.startsWith("\\[x") || source === "$$x+")
                assert.equal(await p.locator("#math").textContent(), source);
            }
            for (const size of [14, 16, 22, 25]) {
              const metrics = await p.evaluate((size) => {
                window.typeset("检查 `feature/iOS` 与 $x$。", size, size * 1.5, 400);
                const code = document.querySelector("#math code");
                return [code.textContent, parseFloat(getComputedStyle(code).fontSize),
                  parseFloat(getComputedStyle(document.querySelector("#math")).lineHeight)];
              }, size);
              assert.equal(metrics[0], "feature/iOS");
              assert.ok(Math.abs(metrics[1] - size * 0.92) < 0.1);
              assert.equal(metrics[2], size * 1.5);
            }
            continue;
          }
          const f = p.frames()[1];
          if (["mermaid", "vegaLite", "svg"].includes(n))
            await f
              .locator("svg")
              .first()
              .waitFor({ state: "attached", timeout: 8000 });
          console.log(
            n,
            (await f.locator("body").innerText({ timeout: 2000 })).slice(
              0,
              150,
            ),
          );
          if (n == "html" || n == "tsx") {
            await f.locator("button").click({ timeout: 3500 });
            assert.equal(
              await f.locator("button").innerText(),
              n == "html" ? "Hi" : "Count 1",
            );
          }
          if (n == "html") {
            assert.equal(
              await f.locator("body").getAttribute("data-isolated"),
              "1",
            );
            assert.deepEqual(requests, []);
          }
          if (n == "js" || n == "ts")
            assert.equal(
              (await f.locator("body").innerText()).trim(),
              n == "js" ? "Hello 👋 </script>" : "6",
            );
          if (n == "css")
            assert.equal(
              await f
                .locator("button")
                .evaluate((e) => getComputedStyle(e).color),
              "rgb(255, 0, 0)",
            );
          if (["mermaid", "vegaLite", "svg"].includes(n))
            assert.ok(await f.locator("svg").count());
        } catch (e) {
          process.exitCode = 1;
          console.error(n, e.message.slice(0, 220));
        }
      }
    } finally {
      await b.close();
    }
  }
})();
