/* ================================================================
   Klusbedrijf Rotterdam — Hoofdscript
   ================================================================ */

/* ── Mobile navigation toggle ──────────────────────────────────── */
(function () {
  const toggle = document.getElementById('navToggle');
  const nav    = document.getElementById('nav');
  if (!toggle || !nav) return;

  toggle.addEventListener('click', () => {
    const open = toggle.getAttribute('aria-expanded') === 'true';
    toggle.setAttribute('aria-expanded', String(!open));
    nav.classList.toggle('open', !open);
  });

  nav.querySelectorAll('.nav-link').forEach(link => {
    link.addEventListener('click', () => {
      toggle.setAttribute('aria-expanded', 'false');
      nav.classList.remove('open');
    });
  });

  document.addEventListener('click', e => {
    if (!nav.contains(e.target) && !toggle.contains(e.target) && nav.classList.contains('open')) {
      toggle.setAttribute('aria-expanded', 'false');
      nav.classList.remove('open');
    }
  });
}());

/* ── Scroll-reveal via IntersectionObserver ─────────────────────── */
(function () {
  const io = new IntersectionObserver((entries) => {
    entries.forEach(e => {
      if (e.isIntersecting) {
        e.target.classList.add('visible');
        io.unobserve(e.target);
      }
    });
  }, { threshold: 0.1 });

  document.querySelectorAll('.reveal').forEach(el => io.observe(el));
}());

/* ── Slideshow ──────────────────────────────────────────────────── */
(function () {
  document.querySelectorAll('.slideshow').forEach(wrapper => {
    const track  = wrapper.querySelector('.slideshow-track');
    const slides = wrapper.querySelectorAll('.slideshow-slide');
    const dots   = wrapper.querySelector('.slideshow-dots');
    const prevBtn = wrapper.querySelector('.slideshow-prev');
    const nextBtn = wrapper.querySelector('.slideshow-next');
    if (!track || slides.length < 2) return;

    let current = 0;
    let timer;
    const INTERVAL = 4800;

    /* Build dots */
    slides.forEach((_, i) => {
      const d = document.createElement('button');
      d.className = 'slideshow-dot' + (i === 0 ? ' active' : '');
      d.setAttribute('aria-label', 'Slide ' + (i + 1));
      d.addEventListener('click', () => goTo(i));
      dots.appendChild(d);
    });

    function goTo(idx) {
      dots.children[current].classList.remove('active');
      current = (idx + slides.length) % slides.length;
      track.style.transform = `translateX(-${current * 100}%)`;
      dots.children[current].classList.add('active');
      resetTimer();
    }

    function resetTimer() {
      clearInterval(timer);
      timer = setInterval(() => goTo(current + 1), INTERVAL);
    }

    if (prevBtn) prevBtn.addEventListener('click', () => goTo(current - 1));
    if (nextBtn) nextBtn.addEventListener('click', () => goTo(current + 1));

    /* Swipe support */
    let startX = 0;
    wrapper.addEventListener('touchstart', e => { startX = e.touches[0].clientX; }, { passive: true });
    wrapper.addEventListener('touchend',   e => {
      const dx = e.changedTouches[0].clientX - startX;
      if (Math.abs(dx) > 40) goTo(dx < 0 ? current + 1 : current - 1);
    });

    resetTimer();
  });
}());

/* ── Lightbox ───────────────────────────────────────────────────── */
(function () {
  const lb    = document.getElementById('lightbox');
  const lbImg = lb ? lb.querySelector('.lb-main-img') : null;
  if (!lb || !lbImg) return;

  const groups = {};
  let lbItems  = [];
  let lbIndex  = 0;

  document.querySelectorAll('[data-lb]').forEach(a => {
    const g   = a.getAttribute('data-lb');
    const src = a.getAttribute('href') || a.getAttribute('data-src');
    if (!src) return;
    if (!groups[g]) groups[g] = [];
    const idx = groups[g].length;
    groups[g].push(src);

    a.addEventListener('click', e => {
      e.preventDefault();
      lbItems = groups[g];
      lbIndex = idx;
      lbImg.src = lbItems[lbIndex];
      lb.classList.add('open');
      document.body.style.overflow = 'hidden';
    });
  });

  function close() {
    lb.classList.remove('open');
    document.body.style.overflow = '';
  }
  function prev() { lbIndex = (lbIndex - 1 + lbItems.length) % lbItems.length; lbImg.src = lbItems[lbIndex]; }
  function next() { lbIndex = (lbIndex + 1) % lbItems.length; lbImg.src = lbItems[lbIndex]; }

  lb.querySelector('.lb-close').addEventListener('click', close);
  lb.querySelector('.lb-prev').addEventListener('click', prev);
  lb.querySelector('.lb-next').addEventListener('click', next);
  lb.addEventListener('click', e => { if (e.target === lb) close(); });

  document.addEventListener('keydown', e => {
    if (!lb.classList.contains('open')) return;
    if (e.key === 'Escape')     close();
    if (e.key === 'ArrowLeft')  prev();
    if (e.key === 'ArrowRight') next();
  });
}());
