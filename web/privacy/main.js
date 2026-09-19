(() => {
  const year = document.getElementById("year");
  if (year) year.textContent = String(new Date().getFullYear());

  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const nodes = document.querySelectorAll(".reveal");

  if (reduceMotion || !("IntersectionObserver" in window)) {
    nodes.forEach((el) => el.classList.add("is-visible"));
  } else {
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          entry.target.classList.add("is-visible");
          observer.unobserve(entry.target);
        });
      },
      { threshold: 0.14, rootMargin: "0px 0px -6% 0px" }
    );
    nodes.forEach((el) => observer.observe(el));
  }

  const sections = [...document.querySelectorAll(".policy-block[id]")];
  const links = [...document.querySelectorAll(".toc a")];
  if (!sections.length || !links.length || !("IntersectionObserver" in window)) return;

  const linkById = new Map(
    links.map((link) => [link.getAttribute("href")?.replace("#", ""), link])
  );

  const sectionObserver = new IntersectionObserver(
    (entries) => {
      const visible = entries
        .filter((e) => e.isIntersecting)
        .sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0];
      if (!visible) return;
      const id = visible.target.id;
      links.forEach((l) => l.classList.remove("is-active"));
      linkById.get(id)?.classList.add("is-active");
    },
    { rootMargin: "-30% 0px -55% 0px", threshold: [0.2, 0.5, 0.8] }
  );

  sections.forEach((section) => sectionObserver.observe(section));
})();
