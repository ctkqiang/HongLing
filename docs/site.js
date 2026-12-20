/* 红绫 HongLing 文档站交互：滚动进度、移动端菜单、滚动显现、数字动画、标签页、复制与截图灯箱。 */
(function () {
  "use strict";

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  var header = document.querySelector(".site-header");
  var progress = document.querySelector(".scroll-progress");
  var scrollTicking = false;

  function updateScrollUi() {
    var scrollTop = window.scrollY || document.documentElement.scrollTop || 0;
    var maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
    if (progress) {
      progress.style.transform = "scaleX(" + Math.min(1, Math.max(0, scrollTop / maxScroll)) + ")";
    }
    if (header) {
      header.classList.toggle("is-scrolled", scrollTop > 10);
    }
    scrollTicking = false;
  }

  window.addEventListener(
    "scroll",
    function () {
      if (!scrollTicking) {
        scrollTicking = true;
        window.requestAnimationFrame(updateScrollUi);
      }
    },
    { passive: true }
  );
  updateScrollUi();

  /* 移动端导航 */
  var navToggle = document.querySelector(".nav-toggle");
  if (navToggle && header) {
    navToggle.addEventListener("click", function () {
      var open = header.classList.toggle("menu-open");
      navToggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    document.querySelectorAll(".mobile-menu a").forEach(function (link) {
      link.addEventListener("click", function () {
        header.classList.remove("menu-open");
        navToggle.setAttribute("aria-expanded", "false");
      });
    });
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape" && header.classList.contains("menu-open")) {
        header.classList.remove("menu-open");
        navToggle.setAttribute("aria-expanded", "false");
        navToggle.focus();
      }
    });
  }

  /* 滚动显现：进入视口后按延迟依次浮现 */
  var revealItems = document.querySelectorAll(".reveal");
  if (reduceMotion || !("IntersectionObserver" in window)) {
    revealItems.forEach(function (item) {
      item.classList.add("is-visible");
    });
  } else {
    var revealObserver = new IntersectionObserver(
      function (entries, observer) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            entry.target.classList.add("is-visible");
            observer.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.12, rootMargin: "0px 0px -40px 0px" }
    );
    revealItems.forEach(function (item) {
      revealObserver.observe(item);
    });
  }

  /* 数字递增动画 */
  function formatNumber(value) {
    return Math.round(value).toLocaleString("en-US");
  }

  function animateCount(el) {
    var target = Number(el.getAttribute("data-count") || "0");
    if (!Number.isFinite(target)) return;
    if (reduceMotion || target === 0) {
      el.textContent = formatNumber(target);
      return;
    }
    var duration = 1300;
    var start = null;
    function tick(timestamp) {
      if (start === null) start = timestamp;
      var elapsed = timestamp - start;
      var progressValue = Math.min(1, elapsed / duration);
      var eased = 1 - Math.pow(1 - progressValue, 4);
      el.textContent = formatNumber(target * eased);
      if (progressValue < 1) {
        window.requestAnimationFrame(tick);
      } else {
        el.textContent = formatNumber(target);
      }
    }
    window.requestAnimationFrame(tick);
  }

  var counters = document.querySelectorAll("[data-count]");
  if (reduceMotion || !("IntersectionObserver" in window) || !("requestAnimationFrame" in window)) {
    counters.forEach(animateCount);
  } else {
    var counterObserver = new IntersectionObserver(
      function (entries, observer) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            animateCount(entry.target);
            observer.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.4 }
    );
    counters.forEach(function (el) {
      counterObserver.observe(el);
    });
  }

  /* 通用标签页（TUI 画廊、安装方式） */
  document.querySelectorAll("[data-tabs]").forEach(function (root) {
    var tabs = Array.prototype.slice.call(root.querySelectorAll('[role="tab"]'));
    var panels = Array.prototype.slice.call(root.querySelectorAll('[role="tabpanel"]'));
    if (!tabs.length) return;

    function activate(name, focusTab) {
      tabs.forEach(function (tab) {
        var selected = tab.getAttribute("data-tab") === name;
        tab.setAttribute("aria-selected", selected ? "true" : "false");
        tab.setAttribute("tabindex", selected ? "0" : "-1");
        if (selected && focusTab) tab.focus();
      });
      panels.forEach(function (panel) {
        var active = panel.getAttribute("data-panel") === name;
        panel.classList.toggle("is-active", active);
        if (active) {
          panel.removeAttribute("hidden");
        } else {
          panel.setAttribute("hidden", "");
        }
      });
    }

    tabs.forEach(function (tab, index) {
      tab.addEventListener("click", function () {
        activate(tab.getAttribute("data-tab"), false);
      });
      tab.addEventListener("keydown", function (event) {
        var nextIndex = index;
        if (event.key === "ArrowRight" || event.key === "ArrowDown") {
          nextIndex = (index + 1) % tabs.length;
        } else if (event.key === "ArrowLeft" || event.key === "ArrowUp") {
          nextIndex = (index - 1 + tabs.length) % tabs.length;
        } else if (event.key === "Home") {
          nextIndex = 0;
        } else if (event.key === "End") {
          nextIndex = tabs.length - 1;
        } else {
          return;
        }
        event.preventDefault();
        activate(tabs[nextIndex].getAttribute("data-tab"), true);
      });
    });
  });

  /* 复制命令与代码片段 */
  function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(text).catch(function () {
        return fallbackCopy(text);
      });
    }
    return fallbackCopy(text);
  }

  function fallbackCopy(text) {
    return new Promise(function (resolve, reject) {
      var textarea = document.createElement("textarea");
      textarea.value = text;
      textarea.setAttribute("readonly", "");
      textarea.style.position = "fixed";
      textarea.style.opacity = "0";
      document.body.appendChild(textarea);
      textarea.select();
      try {
        document.execCommand("copy");
        resolve();
      } catch (error) {
        reject(error);
      } finally {
        document.body.removeChild(textarea);
      }
    });
  }

  var copyTimers = new WeakMap();
  document.querySelectorAll(".copy-btn, [data-copy]").forEach(function (button) {
    var initialLabel = button.querySelector("[data-copy-label]");
    var originalText = initialLabel ? initialLabel.textContent : button.textContent.trim();
    var copiedText = button.getAttribute("data-copied") || "Copied";
    button.addEventListener("click", function () {
      var explicit = button.getAttribute("data-copy");
      var source = button.closest(".code-card, .mini-command, .hero-command");
      var text = explicit || (source ? (source.querySelector("code, pre") || {}).innerText || "" : "");
      if (!text) return;
      copyText(text).then(
        function () {
          button.classList.add("is-copied");
          if (initialLabel) initialLabel.textContent = copiedText;
          else button.textContent = copiedText;
          window.clearTimeout(copyTimers.get(button));
          copyTimers.set(
            button,
            window.setTimeout(function () {
              button.classList.remove("is-copied");
              if (initialLabel) initialLabel.textContent = originalText;
              else button.textContent = originalText;
            }, 1700)
          );
        },
        function () {
          if (initialLabel) initialLabel.textContent = originalText;
        }
      );
    });
  });

  /* 截图灯箱 */
  var lightboxTriggers = document.querySelectorAll("[data-lightbox]");
  if (lightboxTriggers.length) {
    var overlay = document.createElement("div");
    overlay.className = "lightbox";
    overlay.setAttribute("role", "dialog");
    overlay.setAttribute("aria-modal", "true");
    overlay.setAttribute("aria-hidden", "true");
    overlay.innerHTML =
      '<div class="lightbox-inner">' +
      '<button type="button" class="lightbox-close" aria-label="Close">×</button>' +
      '<img alt="">' +
      '<p class="lightbox-caption"></p>' +
      "</div>";
    document.body.appendChild(overlay);
    var overlayImage = overlay.querySelector("img");
    var overlayCaption = overlay.querySelector(".lightbox-caption");
    var closeButton = overlay.querySelector(".lightbox-close");
    var lastTrigger = null;

    function closeLightbox() {
      overlay.classList.remove("is-open");
      overlay.setAttribute("aria-hidden", "true");
      document.body.style.overflow = "";
      if (lastTrigger) lastTrigger.focus();
    }

    function openLightbox(trigger) {
      var image = trigger.querySelector("img");
      if (!image) return;
      lastTrigger = trigger;
      overlayImage.src = image.currentSrc || image.src;
      overlayImage.alt = image.alt || "";
      overlayCaption.textContent = trigger.getAttribute("data-caption") || image.alt || "";
      overlay.classList.add("is-open");
      overlay.setAttribute("aria-hidden", "false");
      document.body.style.overflow = "hidden";
      closeButton.focus();
    }

    lightboxTriggers.forEach(function (trigger) {
      trigger.setAttribute("role", "button");
      trigger.setAttribute("tabindex", "0");
      trigger.addEventListener("click", function () {
        openLightbox(trigger);
      });
      trigger.addEventListener("keydown", function (event) {
        if (event.key === "Enter" || event.key === " ") {
          event.preventDefault();
          openLightbox(trigger);
        }
      });
    });

    closeButton.addEventListener("click", closeLightbox);
    overlay.addEventListener("click", function (event) {
      if (event.target === overlay) closeLightbox();
    });
    document.addEventListener("keydown", function (event) {
      if (event.key === "Escape" && overlay.classList.contains("is-open")) closeLightbox();
    });
  }

  /* 卡片与首屏光标的跟随高光 */
  if (!reduceMotion && window.matchMedia && window.matchMedia("(pointer: fine)").matches) {
    document.querySelectorAll(".card").forEach(function (card) {
      card.addEventListener("pointermove", function (event) {
        var rect = card.getBoundingClientRect();
        card.style.setProperty("--card-x", ((event.clientX - rect.left) / rect.width) * 100 + "%");
        card.style.setProperty("--card-y", ((event.clientY - rect.top) / rect.height) * 100 + "%");
      });
    });
    var heroVisual = document.querySelector(".hero-visual");
    if (heroVisual) {
      heroVisual.addEventListener("pointermove", function (event) {
        var rect = heroVisual.getBoundingClientRect();
        heroVisual.style.setProperty("--mx", ((event.clientX - rect.left) / rect.width) * 100 + "%");
        heroVisual.style.setProperty("--my", ((event.clientY - rect.top) / rect.height) * 100 + "%");
      });
    }
  }

  /* 导航当前章节高亮 */
  var navLinks = Array.prototype.slice.call(document.querySelectorAll(".nav-links a[href^='#']"));
  if (navLinks.length && "IntersectionObserver" in window) {
    var sections = navLinks
      .map(function (link) {
        return document.querySelector(link.getAttribute("href"));
      })
      .filter(Boolean);
    var navObserver = new IntersectionObserver(
      function (entries) {
        entries.forEach(function (entry) {
          if (!entry.isIntersecting) return;
          navLinks.forEach(function (link) {
            link.classList.toggle("is-active", link.getAttribute("href") === "#" + entry.target.id);
          });
        });
      },
      { rootMargin: "-38% 0px -54% 0px", threshold: 0.01 }
    );
    sections.forEach(function (section) {
      navObserver.observe(section);
    });
  }
})();
