![**Thecore** Logo](https://github.com/gabrieletassoni/thecore_ui_layout_taris_website/raw/master/app/assets/images/logo.png)

# Thecore  

**Thecore** is a framework built on the idea of _ATOMS_—modular **Atomic Components** that empower you to create scalable, maintainable web applications. At its core, your Ruby on Rails (RoR) app becomes a lightweight wrapper, depending only on the _Atomic Components_ you truly need.

With **Thecore**, you stop worrying about _how_ to build your app and focus on _what_ to build.  

**Wouldn’t you rather focus on your ideas than reinventing the wheel?**

---

## TL;DR

If you are impatient and want to directly enter the action, head to the [documentation](docs/SUMMARY.md) section of this project.

---

## What Are ATOMS?  

ATOMS are the building blocks of **Thecore**, designed with these principles:  

### 1. **Self-Contained Engines**  
Each _Atomic Component_ is an isolated Rails engine, developed with clear guidelines outlined in this repository.  

### 2. **Pluggable Components**  
Need a specific feature? Add the corresponding _Atomic Component_ to your app’s dependencies.  
Don’t need it anymore? Simply remove it from the `Gemfile` or `gemspec`, and your app will keep running smoothly—without breaking existing business logic.  

### 3. **Tested, Reusable Components**  
Every _Atomic Component_ is rigorously tested. Once verified in one app, it’s reliable in all others, reducing regression testing overhead.  

### 4. **Easily Extensible**  
Enhance _Atomic Components_ with additional functionality or extend them by building new components that depend on the originals. No need to touch established, stable code.

---

## Why **Thecore** Exists  

As a freelance full-stack developer, I’ve always sought smarter ways to manage scalable projects. Over the years, I’ve refined my approach by studying languages, patterns, and technologies that prioritize efficiency and scalability.  

**Thecore** is the culmination of these efforts—a framework born from real-world projects. It has consistently proven its value, helping me handle projects that might seem overwhelming for a solo developer.  

At its heart, **Thecore** provides a foundation where every other _Atomic Component_ grows. Many of these components are shared on GitHub, particularly those that aren’t tied to a specific client’s needs.  

---

## The Philosophy Behind **Thecore**  

I believe in investing time to find the right tools and building a reliable toolbox, rather than diving headfirst into coding without a plan.  

**Thecore** is the result of that philosophy. It saves time, scales effortlessly, and evolves as I use it in my day-to-day work.  

If RoR, sane defaults, and modular engines sound appealing to you, don’t hesitate to explore and contribute. **Thecore** is designed to grow through collaboration.  

---

## Discover Thecore ATOMS  

Explore the public **Thecore** ATOMS [here](https://github.com/gabrieletassoni?tab=repositories&q=thecore&type=public&language=ruby&sort=name). These components cover key aspects of a **Thecore** application:  

- Out-of-the-box **APIs**  
- Seamless **Authentication**  
- Intuitive **Backend UX**  
- Hardware integration, like **Zebra RFID/Barcode scanners**  

---

## Claude Code skills for ATOMs

This repository is also a Claude Code plugin marketplace. Its `thecore-skills` plugin carries the **Behaviour inventory** skill of the ATOM test standard (ADR 0013), which drafts an ATOM's `docs/BEHAVIOUR_INVENTORY.md` and walks the maintainer through confirming it one seam at a time. Install it on the host machine, like `mattpocock-skills`:

```bash
claude plugin marketplace add gabrieletassoni/thecore
claude plugin install thecore-skills@thecore
```

or, on Claude Code 2.1.275 or later, `/plugin install thecore-skills --marketplace gabrieletassoni/thecore`. Then `/behaviour-inventory` in the ATOM's repository.

---

## Get Involved  

Your contributions can make **Thecore** even better:  
- Report bugs  
- Suggest improvements  
- Submit pull requests  

Every bit of input counts!  

---

## Sponsors & Real-World Deployments

**Thecore** is trusted in production by companies that have built their core business on it.

---

### Bancolini SRL Societá Benefit — SPOT Integration Platform

[![Bancolini SRL Societá Benefit](https://www.bancolini.com/wp-content/uploads/2025/02/Logo_bancolini_2025_rgb.svg)](https://www.bancolini.com/soluzioni/tecnologie/spot/)

[**Bancolini SRL Societá Benefit**](https://www.bancolini.com) has been using **Thecore** as the backbone of [**SPOT**](https://www.bancolini.com/soluzioni/tecnologie/spot/) — their flagship integration backend platform — for over 10 years.

SPOT is a modular integration platform built entirely on Thecore, deployed at multiple enterprise clients across industries. It demonstrates how Thecore scales from a single-developer project to a long-running, multi-tenant enterprise backbone with dozens of integrations.

> _"SPOT is our answer to enterprise integration complexity. Thecore’s ATOM architecture lets us deliver domain-specific modules that clients can adopt incrementally — without touching what already works."_
> — Bancolini Engineering Team

---

## Support the Project

Want to see **Thecore** in action? Hire [me](mailto:gabriele.tassoni@gmail.com) as your full-stack developer. I’ll bring **Thecore** technology to your Ruby on Rails projects and demonstrate how it can save time, effort, and resources.

Let’s build smarter, together.
