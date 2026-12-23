# syntax=docker/dockerfile:1
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /app
COPY pom.xml ./
COPY src ./src
RUN --mount=type=cache,target=/root/.m2/repository,sharing=locked mvn -B package

FROM eclipse-temurin:21-jre-alpine
COPY --from=build /app/target/student-app-api-0.0.1-SNAPSHOT.jar /usr/share/myservice/
ENTRYPOINT ["java", "-jar", "/usr/share/myservice/student-app-api-0.0.1-SNAPSHOT.jar"]
EXPOSE 8080
