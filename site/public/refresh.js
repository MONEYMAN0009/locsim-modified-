/* Small progressive enhancements. The page remains usable without this file. */
(function () {
  var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var bar = document.createElement("div");
  bar.className = "refresh-progress";
  bar.setAttribute("aria-hidden", "true");
  document.body.appendChild(bar);

  function progress() {
    var max = document.documentElement.scrollHeight - window.innerHeight;
    var ratio = max > 0 ? window.scrollY / max : 0;
    bar.style.width = Math.max(0, Math.min(1, ratio)) * 100 + "%";
  }
  window.addEventListener("scroll", progress, { passive: true });
  window.addEventListener("resize", progress);
  progress();

  if (reduce || !("IntersectionObserver" in window)) return;
  var targets = document.querySelectorAll(".section, .showcase, .feature, .step, .pg-section, .pg-panel, .pg-card, .pg-status-grid > div");
  if (!targets.length) return;
  document.documentElement.classList.add("reveal-ready");
  var observer = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      if (!entry.isIntersecting) return;
      entry.target.classList.add("is-visible");
      observer.unobserve(entry.target);
    });
  }, { threshold: 0.12, rootMargin: "0px 0px -35px 0px" });
  targets.forEach(function (target, index) {
    target.setAttribute("data-reveal", "");
    target.style.transitionDelay = (index % 4) * 65 + "ms";
    observer.observe(target);
  });
})();