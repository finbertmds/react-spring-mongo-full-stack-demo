package com.ns;

import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;

@SpringBootApplication
public class StudentAppApiApplication {

	public static void main(String[] args) {
		System.out.println("Starting StudentAppApiApplication v1.0");
		SpringApplication.run(StudentAppApiApplication.class, args);
	}

	@Bean
	ApplicationRunner init(StudentRepository studentRepository) {
		return (ApplicationArguments args) -> dataSetup(studentRepository);
	}

	private void dataSetup(StudentRepository studentRepository) {
		System.out.println("Adding student");
		Student student = new Student("Linh","Udemy");
		studentRepository.save(student);
	}
}
