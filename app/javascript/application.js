// Entry point for the build script in your package.json
require("@rails/ujs").start()
require("turbolinks").start()

// The Content-Security-Policy forbids inline event handlers (onclick=…), so
// the few buttons that need one say what they do in a data attribute.
document.addEventListener("click", (event) => {
  const toggle = event.target.closest("[data-toggle-hidden]")
  if (toggle) document.querySelector(toggle.dataset.toggleHidden)?.classList.toggle("hidden")

  if (event.target.closest("[data-reload]")) location.reload()

  const description = event.target.closest("[data-toggle-description]")
  if (description) {
    event.preventDefault()
    window.toggleDescription?.()
  }

  if (event.target.closest("[data-history-back]")) {
    event.preventDefault()
    history.back()
  }

  const copy = event.target.closest("[data-copy]")
  if (copy) {
    event.preventDefault()
    window.copy(copy.dataset.copy)
  }

  const replay = event.target.closest("[data-replay-mockup]")
  if (replay) {
    const details = replay.closest("details")
    window.positionMockupCursor(details)
    window.restartMockupAnimations(details)
  }
})

// "toggle" doesn't bubble, so listen while it is captured.
document.addEventListener("toggle", (event) => {
  const details = event.target
  if (details.matches?.("[data-replay-mockup-on-open]") && details.open) {
    window.positionMockupCursor(details)
    window.restartMockupAnimations(details)
  }
}, true)
// require("@rails/activestorage").start()
// require("channels")

// import './css/markdown.scss'
// import './css/tailwind.css'
// import './css/input.scss'
// import './css/buttons.scss'
// import './css/globes.scss'
// import './css/animations.scss'

import LocalTime from "local-time"

LocalTime.config.i18n["da"] = {
  date: {
    dayNames: [
      "søndag",
      "mandag",
      "tirsdag",
      "onsdag",
      "torsdag",
      "fredag",
      "lørdag"
    ],
    abbrDayNames: [
      "søn",
      "man",
      "tir",
      "ons",
      "tor",
      "fre",
      "lør"
    ],
    monthNames: [
      "januar",
      "februar",
      "marts",
      "april",
      "maj",
      "juni",
      "juli",
      "august",
      "september",
      "oktober",
      "november",
      "december"
    ],
    abbrMonthNames: [
      "jan",
      "feb",
      "mar",
      "apr",
      "maj",
      "jun",
      "jul",
      "aug",
      "sep",
      "okt",
      "nov",
      "dec"
    ],
    yesterday: "i går",
    today: "i dag",
    tomorrow: "i morgen",
    on: "den {date}",
    formats: {
      default: "%d. %b %Y",
      thisYear: "%d. %b"
    }
  },
  time: {
    am: "",
    pm: "",
    singular: "{time}",
    singularAn: "{time}",
    elapsed: "for {time} siden",
    second: "sekund",
    seconds: "sekunder",
    minute: "minut",
    minutes: "minutter",
    hour: "time",
    hours: "timer",
    formats: {
      default: "%H:%M",
      default_24h: "%H:%M"
    }
  },
  datetime: {
    at: "{date} kl. {time}",
    formats: {
      default: "%d. %B %Y kl. %H:%M %Z",
      default_24h: "%d. %B %Y kl. %H:%M %Z"
    }
  }
}
LocalTime.config.i18n["fr"] = {
  date: {
    dayNames: [
      "dimanche",
      "lundi",
      "mardi",
      "mercredi",
      "jeudi",
      "vendredi",
      "samedi"
    ],
    abbrDayNames: [
      "dim.",
      "lun.",
      "mar.",
      "mer.",
      "jeu.",
      "ven.",
      "sam."
    ],
    monthNames: [
      "janvier",
      "février",
      "mars",
      "avril",
      "mai",
      "juin",
      "juillet",
      "août",
      "septembre",
      "octobre",
      "novembre",
      "décembre"
    ],
    abbrMonthNames: [
      "janv.",
      "févr.",
      "mars",
      "avr.",
      "mai",
      "juin",
      "juil.",
      "août",
      "sept.",
      "oct.",
      "nov.",
      "déc."
    ],
    yesterday: "hier",
    today: "aujourd’hui",
    tomorrow: "demain",
    on: "le {date}",
    formats: {
      default: "%e %b %Y",
      thisYear: "%e %b"
    }
  },
  time: {
    am: "",
    pm: "",
    singular: "{time}",
    singularAn: "{time}",
    elapsed: "il y a {time}",
    second: "seconde",
    seconds: "secondes",
    minute: "minute",
    minutes: "minutes",
    hour: "heure",
    hours: "heures",
    formats: {
      default: "%H:%M",
      default_24h: "%H:%M"
    }
  },
  datetime: {
    at: "{date} à {time}",
    formats: {
      default: "%e %B %Y à %H:%M %Z",
      default_24h: "%e %B %Y à %H:%M %Z"
    }
  }
}
LocalTime.start()

// Hack-time:
// We need to set the locale in app/views/layouts/application.html.erb:37
// so that the correct locale is used when rendering the page.
window.LocalTime = LocalTime

// Password visibility toggle
document.addEventListener('turbolinks:load', () => {
  const togglePasswordVisibility = (button) => {
    const passwordInput = button.closest('.password-field-wrapper').querySelector('input[type="password"], input[type="text"]');
    const eyeIcon = button.querySelector('.eye-icon');
    const eyeSlashIcon = button.querySelector('.eye-slash-icon');
    
    if (passwordInput.type === 'password') {
      passwordInput.type = 'text';
      eyeIcon.classList.add('hidden');
      eyeSlashIcon.classList.remove('hidden');
    } else {
      passwordInput.type = 'password';
      eyeIcon.classList.remove('hidden');
      eyeSlashIcon.classList.add('hidden');
    }
  };

  // Attach click handlers to all password toggle buttons
  document.querySelectorAll('.password-toggle').forEach(button => {
    button.addEventListener('click', (e) => {
      e.preventDefault();
      togglePasswordVisibility(button);
    });
  });
});

// A button that only makes sense once its input has something in it.
document.addEventListener("input", (event) => {
  const selector = event.target.dataset?.enables
  if (selector) document.querySelector(selector).disabled = event.target.value.trim() === ""
})

